# Building a Bun package

`ab.build.bun` uses the Bun package from the caller's Nixpkgs set. Z selects
that package in its unstable overlay. A project supplies a Bun text lockfile, a
fixed dependency hash, and an install phase for its deliverable.

Call the builder with a derivation attribute set or a `finalAttrs: { ... }`
function. The [az package](../../../../pkgs/web/abird-az/default.nix) uses the
function form to pass the built package to its release test.

```nix
{ab, pkgs}: let
  inherit (pkgs.lib) fileset;
in
  ab.build.bun {
    pname = "example-site";
    version = "1.0.0";
    src = fileset.toSource {
      root = ./.;
      fileset = fileset.unions [./package.json ./bun.lock ./src];
    };
    bunDepsHash = pkgs.lib.fakeHash; # Replace with the hash Nix reports.
    installPhase = ''
      runHook preInstall
      mkdir -p "$out"
      cp -R dist/. "$out/"
      runHook postInstall
    '';
    allowedReferences = [];
  }
```

The default build phase runs `bun --no-install run build`. Set `buildPhase` for
another command. Supply tools required by project scripts through
`nativeBuildInputs`. Builds provide a `node` executable alias for Bun so
upstream CLI shebangs work in the sandbox. Packages that require Node itself can
supply it explicitly. The package author chooses which files enter the output
and which runtime references it permits. Standard Nix `overrideAttrs` updates to
`src`, `bunDepsSrc`, or `bunDepsHash` also reach dependency acquisition.

## Local source packages

Use `ab.build.bun.source` when a project's `file:` directory dependency points
to shared source elsewhere in a checkout. Supply the project root, its build
fileset and the project-relative directories to materialize. The resulting
source contains those packages as ordinary directories, so the same manifest and
frozen lockfile work in an independent copy.

```nix
source = fileset:
  ab.build.bun.source {
    root = ./.;
    inherit fileset;
    localPackages = ["vendor/platform-db"];
  };
```

Use the same function for `src` and the narrower `bunDepsSrc`. In the checkout,
`vendor/platform-db` can be a relative symlink to the package. Bun's cache holds
external dependencies. Edits to a local module reach the next install without
changing the lockfile or the fixed dependency hash.

## Static sites

`ab.build.bun.webStatic` builds a single static document root. It reads the
package name and version from `package.json`, runs the package's `build` script,
and installs the contents of `outputDir` (default `dist`). Nix enforces zero
runtime store references on the resulting directory. A site's `default.nix`
declares its inputs and output directory. The shared Nix implementation lives in
[web-static.nix](web-static.nix) and the site's `package.json` owns its build
command.

```nix
{ab, pkgs}:
ab.build.bun.webStatic {
  root = ./.;
  sourceFiles = [./src ./index.html];
  bunDepsHash = pkgs.lib.fakeHash; # Replace with the hash Nix reports.
  checkScripts = ["verify"];
}
```

The builder includes `package.json` and `bun.lock` in both acquisition and build
inputs. List project-specific build inputs in `sourceFiles` and local dependency
inputs such as workspace manifests or tarballs in `dependencyFiles`.
`checkScripts` runs the named package scripts in order and defaults to an empty
list. Pass ordinary Nixpkgs package metadata through `meta`.

Use `localPackages` for checkout-relative links to shared source, including
modules imported directly by a build script. For example,
`localPackages = ["vendor/solid-static"];` gives a detached build the same
prerender helpers as the checkout. It uses the same source materialization as
`ab.build.bun.source`.

### Using the builder from another repository

Keep the package constructor and lockfile with the application. The caller pins
`ab/core` and a Nixpkgs set that supplies the qualified Bun, then injects both
through the same interface Z uses.

```nix
let
  core = import abCoreSource;
  ab = core.mk { inherit pkgs; };
in
  pkgs.callPackage ./package.nix { inherit ab; }
```

The `webStatic` example above also works for a browser application whose `build`
script uses `Bun.build` directly. The application owns its entry points and
output layout. Include its build script, workers, service worker and static
assets in `sourceFiles` when used. A project with client rendering can omit
`vendor/solid-static`. A project that prerenders Solid can opt into the
[hydration helpers](../web/README.md#prerendering-a-solid-site).

Use `checkScripts` for inexpensive checks of the built files. For an offline
application, serve the installed root on localhost in an opt-in browser test,
start a worker, load its assets and reload offline after the service worker
takes control. The [static validator](../web/README.md) checks links in HTML.
Only the application knows which files its scripts request or cache. A host can
point nginx directly at the finished directory when deployment is wanted.

## Acquisition and installation

1. A fixed-output derivation uses `bun pm fetch --frozen-lockfile` with
   lifecycle scripts disabled and requests all OS, CPU and libc variants. Bun
   selects the locked cache entries and validates them through its own pack and
   unpack commands. The pack is temporary: Nix hashes the restored directory
   tree, whose identity does not depend on filesystem traversal order. The
   output includes the exact `bun.lock` and excludes Bun's absolute auto-install
   index links. The temporary pack costs scratch space on a cold fetch; it is
   neither stored nor transferred as a dependency artifact.
2. The ordinary build checks its lockfile against the captured copy, copies the
   cache into a fresh writable directory, and installs with
   `--offline --frozen-lockfile --ignore-scripts --backend=copyfile`. Nix
   patches dependency executable shebangs against the supplied build tools. The
   normal Nix sandbox isolates subsequent build and check commands.
3. Only the host platform's selected dependencies enter the install. The shared
   cache can contain additional native binaries. Each supported platform needs a
   functional check for any optional dependency the application uses.

`src` must be a clean project or workspace root containing `package.json` and
`bun.lock`. Keep developer caches, credentials and `node_modules` outside it.
Use `bunDepsSrc` to supply a narrower source for acquisition, for example the
workspace manifests, lockfile and any referenced local inputs. Preserve the
directory layout Bun expects. When a local tarball changes, refresh its lockfile
integrity and the Nix hash. Packages that need lifecycle work can perform their
specific build steps explicitly in the offline build. The builder supports
native builds. Cross-compilation is outside the current contract.

## Updating the hash

After updating dependencies with the selected Bun, review `bun.lock`, set
`bunDepsHash = pkgs.lib.fakeHash;` and run `nix build -L .#<package>.bunDeps`.
Review fetch warnings, especially for optional native packages. Replace the
placeholder with the recursive SHA-256 reported by Nix and build the package.
The hash covers the exact lockfile and the cache tree. Use
`nix build --rebuild .#<package>.bunDeps` to rebuild the dependency artifact,
not just the offline consumer. When changing acquisition, test a cold build of
that same dependency derivation on builders with different build filesystems.

Run the optional Linux packaging test from Z when changing the Bun builder. It
exercises both static and executable outputs.

```sh
nix build -L .#extendedChecks.x86_64-linux.bun-repro
```

To select ARM64 explicitly, build `.#extendedChecks.aarch64-linux.bun-repro` on
an ARM64-capable builder or under emulation. Routine checks do not set up an
emulator.
