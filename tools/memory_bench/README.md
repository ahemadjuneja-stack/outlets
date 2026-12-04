# Product-list memory benchmark (1000 products)

Reproduces the memory problem fixed by the lean `LocalDb` queries and
measures the improvement. Each mode runs as a **separate process** so heap
state cannot leak between measurements.

## Run

```bash
cd tools/memory_bench
dart pub get
dart compile exe bench.dart -o bench_exe
./bench_exe --seed /tmp/outlet-bench-products.db
./bench_exe --old /tmp/outlet-bench-products.db   # previous SELECT * query
./bench_exe --new /tmp/outlet-bench-products.db   # current lean query
```

`--old` selects every column (including `photo_base64`), matching the old
`activeProducts()`. `--new` selects exactly the columns in
`LocalDb._productCols`, which omits `photo_base64` — the photo is read from
its private-storage file, and base64 is loaded one row at a time only for a
Firestore push or a missing-file fallback.

## Measured result (Dart 3.9.2 AOT, 1000 products, ~80 KB base64 each)

| Mode | base64 chars in heap | Peak RSS | Current RSS |
|---|---:|---:|---:|
| old (`SELECT *`) | 80,667,332 | 120.1 MB | 118.5 MB |
| new (lean columns) | 0 | 12.9 MB | 12.8 MB |

**Improvement: ~107 MB less peak RSS (~89%), despite the same 1000 products
and the same photos still existing in SQLite and as files.**

The base64 column is still present in the database (it is the transport copy
for photos pulled from other devices); it is simply no longer selected by
list queries.
