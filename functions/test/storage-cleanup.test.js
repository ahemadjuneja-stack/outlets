'use strict';

// Tests for the Storage lifecycle of share links:
//   - revokeShareLink deletes the link's share/{salt}/ files IMMEDIATELY
//   - cleanupShareStorage (hourly sweep) deletes files of EXPIRED links
//     after the grace period, is idempotent, and never aborts on one
//     bad link.

const { FakeFirestore, FakeBucket } = require('./helpers/fake-firestore');
const share = require('../src/share');

const NOW = 1765000000000; // fixed clock
const HOUR = 60 * 60 * 1000;

async function seedLink(db, {
  uid = 'v1',
  linkId = 'lnk_1',
  salt = 'salt1',
  expiresAt = NOW + 12 * HOUR,
  revokedAt = null,
} = {}) {
  await db.doc(`vendors/${uid}/shareLinks/${linkId}`).set({
    salt,
    tokenHash: 'a'.repeat(64),
    createdAt: NOW - 1000,
    expiresAt,
    revokedAt,
    orderCount: 0,
  });
}

/// Publishes 3 fake thumbnails exactly like publishPhotos does.
function publishFakePhotos(bucket, salt, owner = 'v1') {
  bucket.file(`share/${salt}/cat_c1.jpg`).save(Buffer.from('cat'));
  bucket.file(`share/${salt}/sub_s1.jpg`).save(Buffer.from('sub'));
  bucket.file(`share/${salt}/prod_p1.jpg`).save(Buffer.from('prod'));
  return owner; // silence unused-param lint if extended later
}

describe('share-link Storage cleanup', () => {
  // ---------- immediate deletion on revoke ----------

  test('revokeLink deletes the share/{salt}/ folder IMMEDIATELY', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, {});
    publishFakePhotos(bucket, 'salt1');

    await share.revokeLink({ db, bucket, uid: 'v1', linkId: 'lnk_1', now: NOW });

    const doc = db.docs.get('vendors/v1/shareLinks/lnk_1');
    expect(doc.revokedAt).toBe(NOW);
    expect(bucket.files.size).toBe(0); // all three thumbnails gone
    expect(bucket.deletedPaths.sort()).toEqual([
      'share/salt1/cat_c1.jpg',
      'share/salt1/prod_p1.jpg',
      'share/salt1/sub_s1.jpg',
    ]);
  });

  test('revokeLink NEVER deletes another link\'s folder', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, { linkId: 'lnk_1', salt: 'salt1' });
    await seedLink(db, { linkId: 'lnk_2', salt: 'salt2' });
    publishFakePhotos(bucket, 'salt1');
    publishFakePhotos(bucket, 'salt2');

    await share.revokeLink({ db, bucket, uid: 'v1', linkId: 'lnk_1', now: NOW });

    // Only salt1's files are gone; salt2 is untouched.
    expect([...bucket.files.keys()].every((k) => k.startsWith('share/salt2/'))).toBe(true);
    expect(bucket.files.size).toBe(3);
  });

  test('revokeLink still revokes when Storage deletion fails (best-effort)', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, {});
    publishFakePhotos(bucket, 'salt1');
    // Make every delete throw (simulates a Storage outage).
    bucket.file = ((orig) => (path) => {
      const h = orig.call(bucket, path);
      h.delete = async () => { throw new Error('storage down'); };
      return h;
    })(bucket.file.bind(bucket));

    await share.revokeLink({ db, bucket, uid: 'v1', linkId: 'lnk_1', now: NOW });

    // Revocation must NOT be blocked by the Storage failure.
    const doc = db.docs.get('vendors/v1/shareLinks/lnk_1');
    expect(doc.revokedAt).toBe(NOW);
    expect(bucket.files.size).toBe(3); // files still there; sweep will retry
  });

  test('revoking an ALREADY-revoked link retries the storage cleanup', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, { revokedAt: NOW - 1000 });
    publishFakePhotos(bucket, 'salt1'); // files survived (revoke-time delete failed)

    await share.revokeLink({ db, bucket, uid: 'v1', linkId: 'lnk_1', now: NOW });

    expect(bucket.files.size).toBe(0);
    // revokedAt keeps the ORIGINAL value - no accidental re-stamp.
    const doc = db.docs.get('vendors/v1/shareLinks/lnk_1');
    expect(doc.revokedAt).toBe(NOW - 1000);
  });

  test('revokeLink without a bucket still revokes (backward compat)', async () => {
    const db = new FakeFirestore();
    await seedLink(db, {});
    await expect(share.revokeLink({ db, uid: 'v1', linkId: 'lnk_1', now: NOW }))
      .resolves.toBe(true);
  });

  // ---------- hourly sweep ----------

  test('sweep deletes files for links expired BEYOND the grace period', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    // expired 2h ago, expired 30 min ago (within 1h grace), still active
    await seedLink(db, { linkId: 'lnk_old', salt: 'salt_old', expiresAt: NOW - 2 * HOUR });
    await seedLink(db, { linkId: 'lnk_fresh', salt: 'salt_fresh', expiresAt: NOW - 30 * 60 * 1000 });
    await seedLink(db, { linkId: 'lnk_live', salt: 'salt_live', expiresAt: NOW + 12 * HOUR });
    publishFakePhotos(bucket, 'salt_old');
    publishFakePhotos(bucket, 'salt_fresh');
    publishFakePhotos(bucket, 'salt_live');

    const result = await share.cleanupExpiredShareStorage({ db, bucket, now: NOW });

    expect(result).toEqual({ scanned: 1, cleaned: 1 });
    expect(bucket.files.size).toBe(6); // fresh + live untouched
    expect([...bucket.files.keys()].every((k) => !k.startsWith('share/salt_old/'))).toBe(true);
    const marker = db.docs.get('vendors/v1/shareLinks/lnk_old');
    expect(marker.storageCleanedAt).toBe(NOW);
  });

  test('sweep is idempotent - a cleaned link is never processed twice', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, { linkId: 'lnk_old', salt: 'salt_old', expiresAt: NOW - 2 * HOUR });
    publishFakePhotos(bucket, 'salt_old');

    await share.cleanupExpiredShareStorage({ db, bucket, now: NOW });
    expect(bucket.files.size).toBe(0);

    // Simulate the pathological retry: files reappeared (an old upload)
    // but the marker is set - the second sweep must NOT touch them.
    bucket.file('share/salt_old/prod_p1.jpg').save(Buffer.from('x'));
    const second = await share.cleanupExpiredShareStorage({ db, bucket, now: NOW + 1 });
    expect(second).toEqual({ scanned: 1, cleaned: 0 });
    expect(bucket.files.size).toBe(1);
  });

  test('sweep works across vendors (collection-group scope)', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, { uid: 'v1', linkId: 'lnk_1', salt: 'salt1', expiresAt: NOW - 2 * HOUR });
    await seedLink(db, { uid: 'v2', linkId: 'lnk_2', salt: 'salt2', expiresAt: NOW - 3 * HOUR });
    publishFakePhotos(bucket, 'salt1', 'v1');
    publishFakePhotos(bucket, 'salt2', 'v2');

    const result = await share.cleanupExpiredShareStorage({ db, bucket, now: NOW });

    expect(result.cleaned).toBe(2);
    expect(bucket.files.size).toBe(0);
    expect(db.docs.get('vendors/v1/shareLinks/lnk_1').storageCleanedAt).toBe(NOW);
    expect(db.docs.get('vendors/v2/shareLinks/lnk_2').storageCleanedAt).toBe(NOW);
  });

  test('sweep skips a link with no salt but still cleans the others', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, { linkId: 'lnk_broken', salt: '', expiresAt: NOW - 2 * HOUR });
    await seedLink(db, { linkId: 'lnk_ok', salt: 'salt_ok', expiresAt: NOW - 2 * HOUR });
    publishFakePhotos(bucket, 'salt_ok');

    const result = await share.cleanupExpiredShareStorage({ db, bucket, now: NOW });

    expect(result.scanned).toBe(2);
    expect(result.cleaned).toBe(1); // the salt-less doc is skipped, not fatal
    expect(db.docs.get('vendors/v1/shareLinks/lnk_broken').storageCleanedAt).toBeUndefined();
    expect(db.docs.get('vendors/v1/shareLinks/lnk_ok').storageCleanedAt).toBe(NOW);
  });

  test('sweep does not touch ACTIVE or REVOKED-but-not-expired links', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await seedLink(db, { linkId: 'lnk_live', salt: 'salt_live', expiresAt: NOW + 5 * HOUR });
    // Revoked early, expiresAt still in the future: immediate deletion
    // in revokeLink already handled the files - the sweep has nothing to do.
    await seedLink(db, { linkId: 'lnk_rev', salt: 'salt_rev', expiresAt: NOW + 5 * HOUR, revokedAt: NOW - HOUR });
    publishFakePhotos(bucket, 'salt_live');
    publishFakePhotos(bucket, 'salt_rev');

    const result = await share.cleanupExpiredShareStorage({ db, bucket, now: NOW });

    expect(result.cleaned).toBe(0);
    expect(bucket.files.size).toBe(6);
    expect(db.docs.get('vendors/v1/shareLinks/lnk_rev').storageCleanedAt).toBeUndefined();
  });

  test('deleteShareFiles deletes exactly the salt prefix', async () => {
    const bucket = new FakeBucket('my-bucket');
    publishFakePhotos(bucket, 'salt1');
    publishFakePhotos(bucket, 'salt2');

    const n = await share.deleteShareFiles(bucket, 'salt1');
    expect(n).toBe(3);
    expect(bucket.files.size).toBe(3);
    expect([...bucket.files.keys()].every((k) => k.startsWith('share/salt2/'))).toBe(true);

    // Empty folder: 0 files, no throw.
    await expect(share.deleteShareFiles(bucket, 'saltX')).resolves.toBe(0);
  });
});
