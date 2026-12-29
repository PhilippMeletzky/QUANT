# Optional macOS download limiter

The ordinary `macos/build.sh` build omits the Network Extension. The separate
packager copies that app, compiles the filter for the same CPU architectures
and embeds it in `Contents/Library/SystemExtensions`. Both modes require a
new output path. Neither installs the extension, launches QUANT, changes
network settings or submits the app to Apple for notarization.

## Local build check

Run from the repository root with Xcode and Python 3 available.

```sh
macos/build.sh dist/macos
macos/TrafficFilter/build.sh --stage dist/macos/QUANT.app dist/inspect/QUANT.app
```

The inspection copy has an unsigned host and filter with a placeholder team.
This mode ignores signing variables and needs no profiles. Use it to inspect
the bundle, architecture and metadata only. It cannot test activation or
network performance.

## Developer ID build

Use a fresh, trusted build from this checkout. Increase the host build number
for each extension update. The filter inherits both version fields. Prepare
two explicit macOS Developer ID profiles for the same team and certificate.

| Bundle ID | Capabilities |
| --- | --- |
| `org.quant-community.mac.alpha` | Network Extensions (Content Filter), System Extension installation, App Groups |
| `org.quant-community.mac.alpha.traffic-filter` | Network Extensions (Content Filter), App Groups |

Both signatures use [Apple’s Developer ID content filter entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.networkextension)
`content-filter-provider-systemextension`. The app ID prefix must match the
ten-character team ID. Keep profiles and credentials outside the checkout.
Set the following environment variables for the packaging command only.

```sh
QUANT_TEAM_ID="<team ID>" \
QUANT_SIGN_IDENTITY="<40 hexadecimal digits of the Developer ID Application certificate fingerprint>" \
QUANT_HOST_PROFILE="/path/to/host.provisionprofile" \
QUANT_FILTER_PROFILE="/path/to/filter.provisionprofile" \
macos/TrafficFilter/build.sh --sign dist/macos/QUANT.app dist/signed/QUANT.app
```

This checks the host build stamp and profile metadata, embeds each profile,
signs with hardened runtime and Apple timestamps, then verifies both bundles.
The signing key stays in the local keychain. The build preserves the verified
upstream Node.js signature when present. There is no fallback signing identity.

Before distribution, [notarize and staple the signed app](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution).
Test that build in Applications with macOS approval for the extension and
network filter. Check a new download in the selected app, an unselected
app and the whole-Mac mode. Check that stopping the limit or quitting
QUANT promptly releases paused transfers. Test optional bundled tools too.

## Runtime contract

Both bundles declare `QUANTTrafficGroup` as
`<team ID>.org.quant-community.mac.traffic`. The extension uses this
[app group as the Mach service prefix](https://developer.apple.com/forums/thread/776759)
and appends `.service`. The app and provider use authenticated XPC for the
active limit. A [system extension runs independently of the logged-in user](https://developer.apple.com/documentation/technotes/tn3134-network-extension-provider-deployment),
so the two processes cannot rely on a common user preferences file or group
container. The filter uses the Objective-C name `DownloadFilter` for the
[filter-data provider entry](https://developer.apple.com/documentation/networkextension/neprovider/startsystemextensionmode()).

## What gets limited

The optional filter shares one time budget across new inbound TCP and UDP
flows. **One app** matches the user and process recorded by macOS. Helper
processes that macOS attributes separately, including some browser workers,
can fall outside the selection. **This Mac** also includes traffic without a
known source process and can affect other users of that Mac. A limit can affect
calls and streaming as well as file transfers. Existing connections may need
to be closed and reopened. Loopback endpoints are excluded when identifiable.

QUANT schedules short pieces of a TCP stream and keeps UDP datagrams intact.
Only incoming byte counts enter the calculation. The provider does not persist
traffic, inspect content or send payloads over XPC. If a delay would reach
seven seconds or 512 flows are already paused, data can pass above the target.
The limit ends when the owner disconnects. Idle connections may continue to
be handed to the filter while it is enabled. Choose **Disable network filter**
when finished.

## Verification

Run the standalone TrafficTests suite for process selection, aggregate pacing
across eight simulated downloads, datagram boundaries and excessive backlog.
The staging command compiles a separate test executable. It checks metadata,
the syntax of both signing requirements, transport classification and IPv4
and IPv6 loopback exclusions without activating the staged app or provider.

Neither check measures real network speeds. For a live test use two consenting
clients and a controlled local server on another computer. Establish a baseline,
start the limit and open fresh connections. Compare simultaneous downloads in
the selected process and a second process. Repeat with the whole Mac selected.
Verify recovery on stop, sleep, target exit and QUANT exit. Check the baseline
again after disabling the filter.
