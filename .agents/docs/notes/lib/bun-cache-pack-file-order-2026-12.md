# Bun cache pack file-order variance

A Bun cache pack is not a portable fixed-output artifact. In
[Bun's pack
implementation at `38afee6c8`](https://github.com/oven-sh/bun/blob/38afee6c8/src/install/cache_pack.rs#L450-L522),
package names are sorted, but each package's files are written in filesystem
traversal order. The same locked files, modes and contents can produce different
pack bytes on Btrfs and tmpfs. Do not keep a different `bunDepsHash` for each
builder.

The [Bun builder](../../../../ab/core/packaging/bun/default.nix) uses pack and
unpack to select and validate entries. It restores on the scratch filesystem to
avoid cross-device staging files, rejects absolute cache symlinks and hashes the
restored tree together with the exact `bun.lock`. The build consumes a writable
copy with lifecycle scripts disabled and a frozen, offline install.

When changing acquisition, cold-build **the same dependency derivation** on
different filesystems and compare the output NAR hashes. Rebuilding only the
consumer can reuse an existing dependency output. Test the offline consumer
separately, including dependencies with native variants on each supported
platform. Evaluation is not execution; an emulated native build is neither
cross-compilation nor a physical-hardware test. See the
[Bun packaging guide](../../../../ab/core/packaging/bun/README.md#updating-the-hash).
