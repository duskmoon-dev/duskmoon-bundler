# Changelog

## 10.1.19 - 2026-12-25

- Keep required and optional peer metadata when updating npm packages so
  compatible locked peers survive upgrades and obsolete peers are pruned (#56).

## 10.1.14 - 2026-11-26

- Add `mix npm.check-updates` to preview new npm dependency versions.
  Use `-w` to include workspaces and `-u` to update the manifests.

## 10.1.10 - 2026-11-18

- Preserve structured HTTP stream failure reasons without returning partial
  bodies; require HTTP Fetch RC18 or later (#40).
- Resolve overlapping wildcard exports by Node's prefix and suffix specificity,
  independent of declaration order, with exact-match priority (#26).
- Preserve null export exclusions and prevent filesystem fallbacks from
  exposing blocked package subpaths.

## 10.1.5 - 2026-11-09

- Prune unreachable root and workspace lock records, including flat, nested
  and orphaned transitive records, when dependencies are removed (#21).
- Preserve `peerDependencies`, `peerDependenciesMeta` and peer flags in lock
  records and follow peers when computing reachability.

## 10.1.4 - 2026-11-09

- Reject unsafe lockfile names, versions and locations, and keep package bin
  links and targets inside their package.
- Send `NPM_TOKEN` and configured tokens only to the default or explicitly
  configured registry; registries from `.npmrc` need host-keyed tokens.
- Enforce SRI integrity (multi-hash, strongest algorithm), re-verify cached
  packages and strip setuid/setgid bits on extraction.
- Error on unparseable transitive ranges, resolve dist-tags from packuments and
  apply npm prerelease rules per requirement.

## 10.1.3 - 2026-11-08

- Refresh root and workspace package descriptors during ordinary install while
  preserving satisfiable locked registry records and unchanged lockfile bytes.
- Reject stale package descriptors before frozen installs modify node_modules,
  including workspaces with no registry dependencies.

## 10.1.2 - 2026-11-07

### Changed

- Require the coordinated `http_fetch` 1.0 release candidate family, starting
  at 1.0.0-rc.4, and refresh compatible dependencies.

### Fixed

- Use the same package-location validation for ordinary and frozen installs.
  Repeated installs preserve valid workspace-local pins alongside broader
  hoisted versions, including their complete dependency closure and metadata.
- Preserve that split graph when adding further workspace dependencies or
  rebuilding node_modules from the lockfile.

## 10.1.1 - 2026-11-06

### Fixed

- Preserve satisfiable locked versions, package locations and metadata when
  installing new workspace dependencies. Resolve only missing or incompatible
  edges, and retain explicit full-update behavior.
- Keep unrelated locked versions during targeted updates and leave the lockfile
  unchanged when resolution fails.

## 10.0.1 - 2026-10-14

### Fixed

- Restore required OTP code paths after Mix dependency compilation before npm
  tasks use HTTPS, including when SSL applications are already running.
- Report HTTP bootstrap failures immediately instead of package download timeouts.

## Unreleased

### Changed

- Add explicit project `.npmrc` environment expansion through
  `NPM_EX_EXPAND_PROJECT_NPMRC_ENV` or `:expand_project_npmrc_env`, defaulting
  to off. A project `.npmrc` cannot enable the option itself; user-level
  configuration continues to expand `${VAR}` references.
- Reject registry lock entries without integrity during frozen installs and
  `mix npm.ci`; ordinary installs retain legacy entries with a warning.
- Use one file selection for package inspection, `mix npm.pack` and
  `mix npm.publish`, including directory allowlists, ignore files, required
  entry points and credential exclusions. Reject unsupported bundled dependencies.
- Upload npm tarballs with version metadata and matching integrity; honor
  scoped registry tokens and publish settings, reject private packages, and
  propagate upload failures. Dry runs list packed files without registry access.

### Fixed

- Resolve overlapping package exports by Node-compatible pattern specificity,
  preserving exact matches and explicit null exclusions, including component
  registration imports reported in #26.
- Request publication timestamps for enabled package/version age warnings.
- Retain platform constraints in lock entries and check them offline instead of
  re-fetching optional package metadata on each install.
- Execute compound `mix npm.run` scripts through a shell and quote additional
  arguments to preserve their literal values.
- Honor `.npmrc` scoped registries, isolate packument caches by registry and
  avoid sending another registry's credentials to scoped packages.
- Authenticate registry tarballs, preserve credentials only on same-origin
  redirects, and enforce download and unpacked-size bounds, including raw tar
  archives, GNU sparse logical sizes and extended sparse maps, before extraction.
- Return extraction errors for malformed PAX numeric metadata instead of raising.
- Publish cache entries atomically and retain existing complete entries when a
  download fails. Keep nested package linking and executable bin permissions
  isolated from the shared cache, including symlink installs with `0644` bins.
- Reject unsafe workspace and local-link package names before changing install
  paths, and resolve package bin paths from their package directory.
- Parse wildcard semver components without arithmetic crashes and reject
  malformed hyphen ranges instead of silently broadening them.
- Parse `.npmrc` quoted values and semicolon comments, preserve safe cached
  packuments, and allow legacy installable package names in nested lock records.
- Isolate dependency resolution caches and options so concurrent installations cannot lose their cache when another caller exits or clears it. Preserve nested dependency linking after resolution.
- `mix npm.update` now re-resolves matching lock entries instead of reusing stale versions that still satisfy manifest ranges.
- Validate and restore workspace-local package-lock resolutions during frozen installs, keeping distinct root/workspace versions and nested transitive dependencies without modifying the lockfile.
- Restore declared workspace-local installs during `mix npm.rebuild` and accept them during `mix npm.verify`, while rejecting undeclared shadowing packages or mismatched nested versions.

## 0.7.4

### Fixed

- Preserve file permissions from tarballs during extraction, fixing EACCES for native executables like `tsgo`
- Run package scripts directly with `node` so package `#imports` resolve correctly
- Detect native binaries and execute them directly instead of wrapping in a Node.js loader
- Propagate non-zero exit codes from `mix npm.run` and `mix npm.exec` to the shell
- Accept lockfiles without a policy section in `--frozen` install
- Include `optionalDependencies` in lockfile consistency check for `--frozen` install
- Default registry package installs to copies and relink legacy cache symlinks so ESM package binaries resolve sibling dependencies from project `node_modules`

## 0.7.3

- Skip `browser` field during resolution when its target extension is not in the resolvable set (fixes daisyUI resolving to `.css` when bundling JS)
- Resolve package subpaths directly when no `exports` map is present, instead of falling back to root entry

## 0.7.2

### Fixed

- Extract tarballs with a non-`package/` root directory, such as DefinitelyTyped `@types/*` packages, into the package root.

## 0.7.1

### Fixed

- Skip package versions with blocked transitive exotic dependencies during dependency solving instead of aborting resolution before a safe version can be selected.

## 0.7.0

### Breaking changes

- Reorganize supporting modules under domain namespaces. Compatibility wrapper modules were not retained because `npm_ex` is still pre-1.0.
- Direct exotic dependencies such as `git:`, GitHub shorthands, URLs, and `file:` specs now require an explicit `exotic_deps` allowlist entry.
- Transitive exotic dependencies from published package metadata are blocked by default.
- Lockfiles written without the current dependency security policy are treated as stale.

### Security hardening

- Block transitive git, file, and URL dependency specs from published package metadata by default
- Add `config :npm` support for registry, token, mirror, cache dir, install dir, registry policy, package age warnings, and exotic dependency policy
- Move dependency analysis modules under `NPM.Dependency.*` and node_modules path helpers under `NPM.NodeModules.Path`
- Move supply-chain security helpers under `NPM.Security.*`
- Move lockfile helper modules under `NPM.Lockfile.*`
- Move package metadata helpers under `NPM.Package.*`
- Route JSON decoding through `NPM.JSON` across library modules
- Move health, doctor, environment, and engine checks under `NPM.Diagnostics.*`
- Move registry and `.npmrc` helpers under `NPM.Registry.*` and `NPM.Config.*`
- Move install/runtime helpers under `NPM.Install.*` and `NPM.Node.*`
- Enforce registry origin allowlists for packuments and tarballs
- Record dependency security policy in `npm.lock` and invalidate locks generated with weaker policy
- Block direct exotic dependencies unless their exact specs are listed in `exotic_deps`
- Warn when registry metadata shows newly created packages or freshly published versions
- Add `NPM.Security.Compromised` and `mix npm.audit --osv/--compromised` for OSV-backed malicious package checks
- Merge OSV advisory writes into the shared compromised-package cache and fail online audit on OSV query errors

### Migration map

| Before | After |
| --- | --- |
| `NPM.Audit` | `NPM.Security.Audit` |
| `NPM.CVE` | `NPM.Security.CVE` |
| `NPM.ExoticDeps` | `NPM.Security.ExoticDeps` |
| `NPM.Provenance` | `NPM.Security.Provenance` |
| `NPM.SupplyChain` | `NPM.Security.SupplyChain` |
| `NPM.PackageJSON` | `NPM.Package.JSON` |
| `NPM.Manifest` | `NPM.Package.Manifest` |
| `NPM.ManifestDiff` | `NPM.Package.Manifest.Diff` |
| `NPM.PackageFiles` | `NPM.Package.Files` |
| `NPM.PackageQuality` | `NPM.Package.Quality` |
| `NPM.PackageSpec` | `NPM.Package.Spec` |
| `NPM.PublishConfig` | `NPM.Package.PublishConfig` |
| `NPM.Repository` | `NPM.Package.Repository` |
| `NPM.People` | `NPM.Package.People` |
| `NPM.Keywords` | `NPM.Package.Keywords` |
| `NPM.License` | `NPM.Package.License` |
| `NPM.Funding` | `NPM.Package.Funding` |
| `NPM.Fund` | `NPM.Package.Fund` |
| `NPM.DepGraph` | `NPM.Dependency.Graph` |
| `NPM.GraphOps` | merged into `NPM.Dependency.Graph` |
| `NPM.DepTree` | `NPM.Dependency.Tree` |
| `NPM.DepSort` | `NPM.Dependency.Sort` |
| `NPM.DepRange` | `NPM.Dependency.Range` |
| `NPM.DepConflict` | `NPM.Dependency.Conflict` |
| `NPM.DepFreshness` | `NPM.Dependency.Freshness` |
| `NPM.DepStats` | `NPM.Dependency.Stats` |
| `NPM.DepCheck` | `NPM.Dependency.UsageCheck` |
| `NPM.DepPath` | `NPM.NodeModules.Path` |
| `NPM.PhantomDep` | `NPM.Dependency.Phantom` |
| `NPM.PeerDep` / `NPM.PeerDeps` | `NPM.Dependency.Peer` |
| `NPM.PeerDepsCheck` | `NPM.Dependency.Peer.Check` |
| `NPM.PackageDuplicate` / `NPM.Dependency.Duplicate` | merged into `NPM.Dependency.Dedupe` |
| `NPM.PackageUpdate` / `NPM.Dependency.Update` | merged into `NPM.Dependency.Outdated` |
| `NPM.LockfileCheck` | `NPM.Lockfile.Check` |
| `NPM.LockfileStats` | `NPM.Lockfile.Stats` |
| `NPM.LockMerge` | `NPM.Lockfile.Merge` |
| `NPM.PackageLock` | `NPM.Lockfile.PackageLock` |
| `NPM.Shrinkwrap` | `NPM.Lockfile.Shrinkwrap` |
| `NPM.Health` | `NPM.Diagnostics.Health` |
| `NPM.Doctor` | `NPM.Diagnostics.Doctor` |
| `NPM.EnvCheck` | `NPM.Diagnostics.EnvCheck` |
| `NPM.EngineCheck` | `NPM.Diagnostics.EngineCheck` |
| `NPM.RegistryUrl` | `NPM.Registry.URL` |
| `NPM.RegistryMirror` | `NPM.Registry.Mirror` |
| `NPM.ScopeRegistry` | `NPM.Registry.Scope` |
| `NPM.Token` | `NPM.Registry.Token` |
| `NPM.Npmrc` | `NPM.Config.Npmrc` |
| `NPM.NpmrcMerge` | `NPM.Config.Npmrc.Merge` |
| `NPM.Linker` | `NPM.Install.Linker` |
| `NPM.Link` | `NPM.Install.Link` |
| `NPM.Prune` | `NPM.Install.Prune` |
| `NPM.Rebuild` | `NPM.Install.Rebuild` |
| `NPM.CI` | `NPM.Install.CI` |
| `NPM.ScriptInstall` | `NPM.Install.ScriptInstall` |
| `NPM.ScriptRunner` | `NPM.Install.ScriptRunner` |
| `NPM.Lifecycle` | `NPM.Install.Lifecycle` |
| `NPM.Hooks` | `NPM.Install.Hooks` |
| `NPM.NodeRunner` | `NPM.Node.Runner` |
| `NPM.Exec` | `NPM.Node.Exec` |
| `NPM.Bin` | `NPM.Node.Bin` |
| `NPM.BinResolver` | `NPM.Node.BinResolver` |

## 0.6.1

- Harden tarball extraction against path traversal and absolute-path entries
- Preserve install-script metadata in `npm.lock`
- Warn when dependencies declare ignored lifecycle scripts
- Document that `npm_ex` does not run package lifecycle hooks automatically, mitigating install-time credential stealers

## 0.6.0

- Move resolution modules under `NPM.Resolution`: `PackageResolver`, `Exports`, and `Conditional`
- Support nested conditional package exports, array targets, and wildcard export patterns in `NPM.Resolution.Exports`
- Add package `imports` resolution for internal specifiers such as `#compiler/builders`
- Add `NPM.Resolution.PackageResolver.nearest_package/1` and `NPM.Resolution.PackageResolver.package_root/2`
- Harden package resolution for modern packages such as Svelte and `@jridgewell/*`
- Fix optional tarball linker test isolation

## 0.5.3

- Add `NPM.PackageResolver.relative_import_path/3` — compute relative import paths between files within a project root, with guaranteed `./`/`../` prefix

## 0.5.2

- Add `NPM.PackageResolver` — Node.js module resolution algorithm (specifier parsing, `node_modules` traversal, `package.json` entry points, extension probing)
- Fix ETS race condition in `NPM.Resolver` cache initialization
- Fix `NPM.Cache.ensure/5` spec and docs to include `{:ok, :missing_optional}` return
- Fix dead code in `NPM.PeerDeps` version matching (redundant boolean case)
- Fix `NPM.FileSize.by_extension/1` dead `||` branch (`Path.extname` never returns nil)
- Fix `NPM.DepSort.install_order/1` dead `{:error, :cycle}` branch
- Fix crash in `NPM.Install.Linker` nested version resolution on unparseable versions
- Replace blanket `rescue _` with specific exception types across the codebase
- Flatten nesting in `expand_all_optional_deps`, `solver_dependencies`, `select_group`
- Bump ex_dna `~> 1.1` → `~> 1.3`

## 0.5.1

- Platform-agnostic lockfile: `npm.lock` now includes all optional platform bindings, not just the current platform
- Only install matching platform bindings into `node_modules` at link time
- Lockfiles are now portable across OS/arch — same as npm's `package-lock.json` behavior

## 0.5.0

- Add `NPM.install/2` for script context — works like `Mix.install/2`, installs to a content-addressed cache directory without requiring a Mix project
- Add `NPM.installed?/0`, `NPM.install_dir!/0`, `NPM.node_modules_dir!/0` helpers
- `mix npm.install` now accepts multiple packages: `mix npm.install lodash react vue`
- Fix infinite loop when a package lists itself as a dependency (e.g. `sqlite-napi`)

## 0.4.6

- Add packument disk cache (`~/.npm_ex/packuments/`) with 1h TTL — avoids refetching registry metadata on repeat installs
- Skip resolution entirely when lockfile matches `package.json` and `node_modules` is intact

## 0.4.5

- Switch default linker strategy from symlink to copy, fixing ESM module resolution for cached packages
- Fix `NodeRunner` entrypoint resolution to follow bin symlinks correctly
- Cache platform binding selection results, reducing resolve time from ~35s to ~1.5s for packages like `oxfmt`
- Generalize platform binding family detection for both old-style (`@oxfmt/darwin-arm64`) and new-style (`@oxfmt/binding-darwin-arm64`) naming
- Avoid grouping non-platform optional dependencies (e.g. `@babel/core`) as platform variants

## 0.4.4

- Fix npm registry packument decoding for optional platform dependency inspection
- Select the correct platform-specific optional binding for packages like `oxfmt` and `oxlint`
- Keep `mix npm.exec` running binaries through Node instead of shell string spawning
- Preserve `optional_dependencies` in `npm.lock`
- Skip linking crashes when optional packages are unavailable

## 0.4.3

- Fix `mix npm.exec` to resolve binaries via `NPM.Node.Exec.which/2` and run them through Node instead of shell string spawning
- Preserve `optional_dependencies` in `npm.lock`
- Skip linking missing optional packages instead of crashing during install
- Add focused test coverage for exec environment, cached Node runner execution, optional runtime linking, and resolver optional dependency handling

## 0.4.2

- Speculative parallel prefetch of transitive dependencies before solving — fetches the full dep tree breadth-first with 16 concurrent requests
- Deduplicate `format_size`/`format_bytes` across 8 modules into `NPM.Format.bytes/1`

## 0.4.1

- Fix mix tasks crashing with `unknown registry: Req.Finch` when host app hasn't started the HTTP stack

## 0.4.0

### New Mix Tasks (21 new, 43 total)

- `mix npm.init` — create a new `package.json`
- `mix npm.update` — update all or specific packages
- `mix npm.outdated` — show packages with newer versions available
- `mix npm.tree` — display full dependency tree
- `mix npm.why` / `mix npm.explain` — explain why a package is installed
- `mix npm.info` / `mix npm.view` — show package details from the registry
- `mix npm.search` — search the npm registry
- `mix npm.run` — run scripts from `package.json`
- `mix npm.exec` — execute binaries from `node_modules/.bin/`
- `mix npm.ci` — frozen lockfile install (CI shortcut)
- `mix npm.check` / `mix npm.verify` — verify installation state
- `mix npm.clean` — remove `node_modules/`
- `mix npm.cache` — manage global cache
- `mix npm.config` / `mix npm.set` — show and modify configuration
- `mix npm.version` — show npm_ex version
- `mix npm.link` — link local packages for development
- `mix npm.diff` — show lockfile changes since last commit
- `mix npm.pack` — create a tarball of the current package
- `mix npm.audit` — check for security vulnerabilities
- `mix npm.dedupe` — re-resolve to minimize duplicates
- `mix npm.prune` — remove extraneous packages
- `mix npm.fund` — show package funding info
- `mix npm.rebuild` — clean and reinstall from lockfile
- `mix npm.uninstall` — alias for `npm.remove`
- `mix npm.deps` — list installed packages (`mix deps`-style output)
- `mix npm.deprecations` — show deprecated packages
- `mix npm.doctor` — diagnose common setup problems
- `mix npm.licenses` — list dependency licenses
- `mix npm.ls` — alias for `mix npm.list`
- `mix npm.publish` — publish package to registry
- `mix npm.shrinkwrap` — generate npm-shrinkwrap.json
- `mix npm.size` — estimate installed package sizes
- `mix npm.stats` — show dependency statistics
- `mix npm.token` — manage registry auth tokens
- `mix npm.completion` — shell completion helpers

### Install UX

- `mix deps`-style output after install — packages listed as `* name version (npm registry)`
- Progress reporting for resolution, fetching, and linking steps
- Structured error messages with actionable suggestions
- Lockfile diff output showing added/removed/updated packages on install
- Project setup checklist (`NPM.ProjectInit`)

### Dependency Analysis (30+ modules)

- `NPM.DepGraph` — adjacency list, fan-in/out, cycle detection, orphans
- `NPM.GraphOps` — transitive closure, shortest path, impact scoring
- `NPM.DepSort` — topological sorting, parallel install levels
- `NPM.DepRange` — classify ranges (exact, caret, tilde, star, file, git, url)
- `NPM.DepConflict` — detect version conflicts between dependency groups
- `NPM.DepFreshness` — classify package freshness (current, outdated, ancient)
- `NPM.DepStats` — aggregate statistics (scope distribution, version breakdown)
- `NPM.DepPath` — resolve bin and module paths within node_modules
- `NPM.DepCheck` — verify installed tree matches lockfile
- `NPM.PhantomDep` — detect undeclared (phantom) dependencies
- `NPM.HoistingConflict` — detect version conflicts from hoisting
- `NPM.PeerDep` / `NPM.PeerDepsCheck` — peer dependency validation
- `NPM.PackageUpdate` — compute available major/minor/patch updates
- `NPM.OutdatedReport` — npm outdated-style table formatting
- `NPM.SnapshotDiff` — lockfile snapshot comparison
- `NPM.Package.Manifest.Diff` — diff two package.json files
- `NPM.IntegrityCheck` — verify installed packages match lockfile
- `NPM.LockfileCheck` / `NPM.LockfileStats` — lockfile validation and metrics

### Package Metadata (20+ modules)

- `NPM.Validate` — package.json schema validation
- `NPM.Engines` / `NPM.NodeVersion` — engine constraints and .nvmrc/.tool-versions parsing
- `NPM.Compat` — Node.js version compatibility checking
- `NPM.Package.Funding` — funding field parsing
- `NPM.TypeField` — module type detection (ESM/CJS)
- `NPM.SideEffects` — tree-shaking side-effects field
- `NPM.Conditional` — conditional exports/imports resolution
- `NPM.Exports` / `NPM.TypesResolution` — package exports and types resolution
- `NPM.Package.PublishConfig` — publish configuration
- `NPM.Corepack` — packageManager field parsing
- `NPM.Package.Quality` — metadata quality scoring
- `NPM.Package.Files` — files field and .npmignore analysis
- `NPM.BundleAnalysis` — bundle-friendliness scoring
- `NPM.ImportMap` — browser import map generation
- `NPM.TypesCompanion` — suggest @types/* companion packages
- `NPM.Install.ScriptRunner` — script analysis and pattern detection
- `NPM.ReleaseNotes` — changelog version extraction

### Security & Supply Chain

- `NPM.CVE` — CVE detection and scoring
- `NPM.SBOM` — software bill of materials generation
- `NPM.SupplyChain` — supply chain risk assessment
- `NPM.Provenance` — package provenance verification
- `NPM.DeprecationAnalysis` — deprecation severity analysis

### Configuration

- `NPM.Config.Npmrc` — .npmrc file parsing
- `NPM.Config.Npmrc.Merge` — multi-layer .npmrc resolution (project → user → global)
- `NPM.Registry.URL` — registry URL resolution with scope support
- `NPM.InstallStrategy` — hoisted/nested/isolated install strategies
- `NPM.Workspaces` — workspace configuration and glob matching
- `NPM.Migration` — npm version migration guidance

### Infrastructure

- `NPM.Compiler` — Mix compiler for automatic npm installs
- `NPM.CacheStats` — cache hit/miss metrics and disk usage
- `NPM.ProgressReporter` — structured progress output
- `NPM.ErrorMessage` — error formatting with suggestions
- `NPM.DepsOutput` — `mix deps`-style package listing
- `NPM.Diagnostics` — project health diagnostics
- `NPM.Gitignore` — .gitignore management for npm projects

### Other

- `devDependencies` support (`--save-dev`, `--production`)
- `optionalDependencies` support (`--save-optional`)
- `--save-exact` flag for pinning exact versions
- `node_modules/.bin/` executable linking
- `overrides` support in `package.json`
- Custom registry URL via `NPM_REGISTRY` env var
- Auth token support via `NPM_TOKEN` env var
- SHA-256 integrity verification (in addition to SHA-512 and SHA-1)
- Retry with exponential backoff for failed HTTP requests
- `file:` dependency references
- 2,697 tests (up from 64)

## 0.3.1

- Rename repository to [npm_ex](https://github.com/dannote/npm_ex)

## 0.3.0

- `mix npm.remove` — remove a package from `package.json`
- `mix npm.list` — show installed packages with versions
- `mix npm.install --frozen` — fail if lockfile is stale (CI mode)
- Fix scoped package parsing (`@scope/pkg@^1.0` was splitting incorrectly)
- Timing output for resolve and install steps
- Rename `install/2` to `add/2` in the public API
- Expand test suite to 64 tests

## 0.2.0

- Global package cache at `~/.npm_ex/cache/` — download once, reuse across projects
- `node_modules/` linking via symlinks (unix) or copies (Windows)
- Hoisted flat layout
- Switch from `:httpc` to Req for HTTP
- Add `mix npm.get` task
- Add credo, ex_slop, ex_dna, dialyzer
- Add unit and integration tests
- Add GitHub Actions CI

## 0.1.0

Initial release.

- `mix npm.install` — resolve and install all deps from `package.json`
- `mix npm.install <pkg>` — add a package and install
- PubGrub dependency resolution via `hex_solver`
- npm registry client with abbreviated packuments
- SHA-512 integrity verification
- `npm.lock` lockfile for reproducible installs
