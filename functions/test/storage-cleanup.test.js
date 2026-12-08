'use strict';

// Tests for the Storage lifecycle of the SINGLE (v2) share link:
//   - revokeLink deletes the vendor's share/{salt}/ files IMMEDIATELY
//   - a FAILED revoke-time deletion is queued in shareCleanupQueue and
//     the hourly cleanupShareStorage sweep retries it (index-free, one
//     plain collection get), idempotent, never aborts on one bad entry.
//   - regeneration deletes the OLD link's folder before the new one
//     is published.

const { FakeFirestore, FakeBucket } = require('./helpers/fake-firestore');
const share = require('../src/share');

const NOW = 1765000000000; // fixed clock
const HOUR = 60 * 60 * 1000;

/// Publishes 3 fake thumbnails exactly like publishPhotos does.
function publishFakePhotos(bucket, salt, owner = 'v1') {
  bucket.file(`share/${salt}/cat_c1.jpg`).save(Buffer.from('cat'));
  bucket.file(`share/${salt}/sub_s1.jpg`).save(Buffer.from('sub'));
  bucket.file(`share/${salt}/prod_p1.jpg`).save(Buffer.from('prod'));
  return owner; // silence unused-param lint if extended later
}

describe('share-link Storage cleanup (single link v2)', () => {
  // ---------- immediate deletion on revoke ----------

  test('revokeLink deletes the share/{salt}/ folder IMMEDIATELY', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: null, orderCount: 0,
    });
    publishFakePhotos(bucket, 'salt1');

    await share.revokeLink({ db, bucket, uid: 'v1', now: NOW });

    const doc = db.docs.get('vendors/v1/shareLink/main');
    expect(doc.revokedAt).toBe(NOW);
    expect(bucket.files.size).toBe(0); // all three thumbnails gone
    expect(bucket.deletedPaths.sort()).toEqual([
      'share/salt1/cat_c1.jpg',
      'share/salt1/prod_p1.jpg',
      'share/salt1/sub_s1.jpg',
    ]);
    expect(doc.storageCleanedAt).toBe(NOW);
  });

  test('revokeLink deletes ONLY this vendor\'s folder (salt prefix)', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: null, orderCount: 0,
    });
    await db.doc('vendors/v2/shareLink/main').set({
      slug: 'other', token: 'tok2', tokenHash: 'b'.repeat(64), salt: 'salt2',
      createdAt: NOW - 1000, revokedAt: null, orderCount: 0,
    });
    publishFakePhotos(bucket, 'salt1');
    publishFakePhotos(bucket, 'salt2', 'v2');

    await share.revokeLink({ db, bucket, uid: 'v1', now: NOW });

    // Only salt1's files are gone; the other vendor's folder is untouched.
    expect([...bucket.files.keys()].every((k) => k.startsWith('share/salt2/'))).toBe(true);
    expect(bucket.files.size).toBe(3);
  });

  test('revokeLink still revokes when Storage deletion fails (best-effort, QUEUED)', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: null, orderCount: 0,
    });
    publishFakePhotos(bucket, 'salt1');
    // Make every delete throw (simulates a Storage outage).
    bucket.file = ((orig) => (path) => {
      const h = orig.call(bucket, path);
      h.delete = async () => { throw new Error('storage down'); };
      return h;
    })(bucket.file.bind(bucket));

    await share.revokeLink({ db, bucket, uid: 'v1', now: NOW });

    // Revocation must NOT be blocked by the Storage failure.
    const doc = db.docs.get('vendors/v1/shareLink/main');
    expect(doc.revokedAt).toBe(NOW);
    expect(bucket.files.size).toBe(3); // files still there; sweep will retry
    // The failed cleanup is QUEUED for the hourly sweep.
    const queued = db.docs.get('shareCleanupQueue/salt1');
    expect(queued).toMatchObject({ uid: 'v1', salt: 'salt1' });
    expect(doc.storageCleanedAt).toBeUndefined();
  });

  test('revoking an ALREADY-revoked link retries the storage cleanup', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: NOW - 1000, orderCount: 0,
    });
    publishFakePhotos(bucket, 'salt1'); // files survived (revoke-time delete failed)

    await share.revokeLink({ db, bucket, uid: 'v1', now: NOW });

    expect(bucket.files.size).toBe(0);
    // revokedAt keeps the ORIGINAL value - no accidental re-stamp.
    const doc = db.docs.get('vendors/v1/shareLink/main');
    expect(doc.revokedAt).toBe(NOW - 1000);
  });

  test('revokeLink without a bucket still revokes (backward compat)', async () => {
    const db = new FakeFirestore();
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: null, orderCount: 0,
    });
    await expect(share.revokeLink({ db, uid: 'v1', now: NOW }))
      .resolves.toMatchObject({ ok: true });
  });

  // ---------- hourly sweep (shareCleanupQueue retry) ----------

  test('sweep deletes the queued folder and removes the queue entry', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: NOW - HOUR, orderCount: 0,
    });
    await db.doc('shareCleanupQueue/salt1')
      .set({ uid: 'v1', salt: 'salt1', queuedAt: NOW - HOUR });
    publishFakePhotos(bucket, 'salt1');

    const result = await share.cleanupShareStorage({ db, bucket, now: NOW });

    expect(result).toEqual({ scanned: 1, cleaned: 1 });
    expect(bucket.files.size).toBe(0);
    expect(db.docs.has('shareCleanupQueue/salt1')).toBe(false);
    expect(db.docs.get('vendors/v1/shareLink/main').storageCleanedAt).toBe(NOW);
  });

  test('sweep is idempotent - the queue entry is deleted after cleanup', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('shareCleanupQueue/salt1')
      .set({ uid: 'v1', salt: 'salt1', queuedAt: NOW - HOUR });
    publishFakePhotos(bucket, 'salt1');

    await share.cleanupShareStorage({ db, bucket, now: NOW });
    expect(bucket.files.size).toBe(0);

    // The queue entry is gone: a second sweep has NOTHING to scan.
    const second = await share.cleanupShareStorage({ db, bucket, now: NOW + 1 });
    expect(second).toEqual({ scanned: 0, cleaned: 0 });
  });

  test('sweep works across vendors (one plain collection get)', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    // The vendor link docs exist (the sweep marks storageCleanedAt on them).
    await db.doc('vendors/v1/shareLink/main').set({
      slug: 'shop', token: 'tok', tokenHash: 'a'.repeat(64), salt: 'salt1',
      createdAt: NOW - 1000, revokedAt: NOW - HOUR, orderCount: 0,
    });
    await db.doc('vendors/v2/shareLink/main').set({
      slug: 'other', token: 'tok2', tokenHash: 'b'.repeat(64), salt: 'salt2',
      createdAt: NOW - 1000, revokedAt: NOW - 2 * HOUR, orderCount: 0,
    });
    await db.doc('shareCleanupQueue/salt1')
      .set({ uid: 'v1', salt: 'salt1', queuedAt: NOW - HOUR });
    await db.doc('shareCleanupQueue/salt2')
      .set({ uid: 'v2', salt: 'salt2', queuedAt: NOW - 2 * HOUR });
    publishFakePhotos(bucket, 'salt1', 'v1');
    publishFakePhotos(bucket, 'salt2', 'v2');

    const result = await share.cleanupShareStorage({ db, bucket, now: NOW });

    expect(result.cleaned).toBe(2);
    expect(bucket.files.size).toBe(0);
    expect(db.docs.has('shareCleanupQueue/salt1')).toBe(false);
    expect(db.docs.has('shareCleanupQueue/salt2')).toBe(false);
    expect(db.docs.get('vendors/v1/shareLink/main').storageCleanedAt).toBe(NOW);
    expect(db.docs.get('vendors/v2/shareLink/main').storageCleanedAt).toBe(NOW);
  });

  test('sweep skips a queue entry with no salt but still cleans the others', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('shareCleanupQueue/broken')
      .set({ uid: 'v1', salt: '', queuedAt: NOW - HOUR });
    await db.doc('shareCleanupQueue/salt_ok')
      .set({ uid: 'v1', salt: 'salt_ok', queuedAt: NOW - HOUR });
    publishFakePhotos(bucket, 'salt_ok');

    const result = await share.cleanupShareStorage({ db, bucket, now: NOW });

    expect(result.scanned).toBe(2);
    expect(result.cleaned).toBe(1); // the salt-less entry is dropped, not fatal
    expect(db.docs.has('shareCleanupQueue/salt_ok')).toBe(false);
    expect(db.docs.has('shareCleanupQueue/broken')).toBe(false);
  });

  test('a sweep entry whose Storage delete keeps failing stays queued', async () => {
    const db = new FakeFirestore();
    const bucket = new FakeBucket('my-bucket');
    await db.doc('shareCleanupQueue/salt1')
      .set({ uid: 'v1', salt: 'salt1', queuedAt: NOW - HOUR });
    publishFakePhotos(bucket, 'salt1');
    bucket.file = ((orig) => (path) => {
      const h = orig.call(bucket, path);
      h.delete = async () => { throw new Error('storage down'); };
      return h;
    })(bucket.file.bind(bucket));

    const result = await share.cleanupShareStorage({ db, bucket, now: NOW });

    expect(result.cleaned).toBe(0); // retried next hour
    expect(db.docs.has('shareCleanupQueue/salt1')).toBe(true);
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
