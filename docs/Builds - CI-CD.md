# Build for CI/CD

## Manual Builds

Run `./build.ps1` with PowerShell 7 to build the solution and generate both
`Lite.StateMachine` and `Lite.StateMachine.DotGraph` packages. The `publish/`
directory receives each package's `.nupkg` and `.snupkg` files. This script stages
local artifacts; it does not upload them. The GitHub release workflow also packs
and publishes both packages under its existing release conditions.

The script preserves the ignored Graphviz asset cache and stops on build/pack
errors. It uses each project's version metadata; currently both packages inherit
the shared `AssemblyVersion` from `Directory.Build.props`.

## GitHub Actions

GitHub Actions uses that declared version as the release base for both packages:

* Pushes to `develop` publish prereleases such as `2.4.2-pre.123.1`; the final
  numbers are the workflow run number and attempt, so reruns get unique versions.
* Pull requests produce downloadable packages such as `2.4.2-pr.110.123.1`
  without publishing to NuGet or creating tags.
* Pushes to `master` publish the declared stable version and then create its
  `v` tag (for example, `v2.4.2`, or `v1.2.3.4` for a four-component version).
  Update `AssemblyVersion` deliberately before each new stable release. An
  existing tag at another commit stops the release; tags are never moved.

Stable reruns at the same commit can finish an interrupted publication/tagging
operation. Package publishing uses the existing `NUGET_AUTH_TOKEN` secret;
the tagging job uses GitHub's token with `contents: write` permission. The
workflow does not edit version files or commit changes to the repository.
