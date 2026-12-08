'use strict';

// Minimal in-memory fake of the Firestore Admin SDK surface used by the
// share-link functions: doc().get/set/update/delete,
// collection().where().limit().get(), collectionGroup().where().limit()
// .get() and runTransaction. No emulator, no network.

const { Readable } = require('stream');

function clone(v) {
  return v === undefined ? undefined : JSON.parse(JSON.stringify(v));
}

class FakeSnapshot {
  constructor(ref, data) {
    this.ref = ref;
    this.id = ref ? ref.id : null;
    this._data = data === undefined ? null : data;
    this.exists = this._data !== null;
  }
  data() {
    return this._data === null ? undefined : this._data;
  }
}

class FakeDocRef {
  constructor(store, path) {
    this.store = store;
    this.path = path;
    this.id = path.split('/').pop();
  }
  async get() {
    return new FakeSnapshot(this, this.store.docs.has(this.path)
      ? clone(this.store.docs.get(this.path)) : undefined);
  }
  async set(data, opts) {
    const prev = this.store.docs.get(this.path);
    const next = (opts && opts.merge) && prev
      ? { ...prev, ...clone(data) }
      : clone(data);
    this.store.docs.set(this.path, next);
  }
  async update(patch) {
    if (!this.store.docs.has(this.path)) {
      throw new Error(`update on missing doc ${this.path}`);
    }
    this.store.docs.set(this.path, {
      ...this.store.docs.get(this.path),
      ...clone(patch),
    });
  }
  async delete() {
    this.store.docs.delete(this.path);
  }
}

class FakeQuery {
  constructor(store, predicate, limit) {
    this.store = store;
    this.predicate = predicate;
    this._limit = limit;
  }
  where(field, op, value) {
    const parent = this;
    const cmp = OPS[op];
    if (!cmp) throw new Error(`FakeQuery: unsupported operator ${op}`);
    return new FakeQuery(this.store, (snap) => {
      if (!parent.predicate(snap)) return false;
      const v = snap.data()[field];
      if (op === '!=') return v !== undefined && v !== value; // field must exist
      if (v === undefined || v === null) return false; // range ops skip null/missing
      return cmp(v, value);
    }, this._limit);
  }
  limit(n) {
    return new FakeQuery(this.store, this.predicate, n);
  }
  async get() {
    let docs = [];
    for (const [path, data] of this.store.docs) {
      const ref = new FakeDocRef(this.store, path);
      const snap = new FakeSnapshot(ref, clone(data));
      if (this.predicate(snap)) docs.push(snap);
    }
    if (this._limit != null) docs = docs.slice(0, this._limit);
    return { docs, empty: docs.length === 0, size: docs.length };
  }
}

class FakeCollectionRef {
  constructor(store, path) {
    this.store = store;
    this.path = path;
    this._base = (snap) => snap.ref.path.startsWith(`${this.path}/`);
  }
  where(field, op, value) {
    const base = this._base;
    const q = new FakeQuery(this.store, base);
    return q.where(field, op, value);
  }
  limit(n) {
    return new FakeQuery(this.store, this._base, n);
  }
  async get() {
    return new FakeQuery(this.store, this._base).get();
  }
}

class FakeFirestore {
  constructor() {
    this.docs = new Map();
  }
  doc(path) {
    return new FakeDocRef(this, path);
  }
  collection(path) {
    return new FakeCollectionRef(this, path);
  }
  collectionGroup(name) {
    const prefix = `/${name}/`;
    const base = (snap) => snap.ref.path.includes(prefix);
    return {
      where: (field, op, value) => {
        const q = new FakeQuery(this, base);
        const filtered = q.where(field, op, value);
        return {
          limit: (n) => ({
            get: () => filtered.limit(n).get(),
          }),
          get: () => filtered.get(),
        };
      },
    };
  }
  async runTransaction(fn) {
    // Sequential, immediate-apply transactions: enough for these tests.
    const tx = {
      get: async (ref) => ref.get(),
      set: (ref, data, opts) => ref.set(data, opts),
      update: (ref, patch) => ref.update(patch),
      delete: (ref) => ref.delete(),
    };
    return fn(tx);
  }
}

class FakeBucket {
  constructor(name) {
    this.name = name || 'fake-bucket';
    this.files = new Map();
    this.deletedPaths = [];
  }
  file(path) {
    const self = this;
    return {
      path,
      async save(bytes) {
        self.files.set(path, bytes);
      },
      /// Admin SDK shape: download() resolves to [Buffer].
      async download() {
        return [self.files.get(path)];
      },
      /// Admin SDK shape: exists() resolves to [boolean].
      async exists() {
        return [self.files.has(path)];
      },
      /// Admin SDK shape: a readable stream of the object bytes.
      createReadStream() {
        const bytes = self.files.get(path) || Buffer.alloc(0);
        return Readable.from([Buffer.from(bytes)]);
      },
      async delete() {
        if (!self.files.has(path)) {
          const err = new Error(`no such object: ${path}`);
          err.code = 404;
          throw err;
        }
        self.files.delete(path);
        self.deletedPaths.push(path);
      },
    };
  }
  /// Admin SDK shape: getFiles({prefix}) resolves to [files, ApiResponse].
  async getFiles({ prefix } = {}) {
    const list = [];
    for (const path of this.files.keys()) {
      if (!prefix || path.startsWith(prefix)) {
        list.push({ path, delete: () => this.file(path).delete() });
      }
    }
    return [list];
  }
}

const OPS = {
  '==': (a, b) => a === b,
  '!=': (a, b) => a !== b,
  '<': (a, b) => a < b,
  '<=': (a, b) => a <= b,
  '>': (a, b) => a > b,
  '>=': (a, b) => a >= b,
};

module.exports = { FakeFirestore, FakeBucket, FakeDocRef };
