# Light Media for iOS

## Network media discovery (3.15)

My Music, My Videos and Settings → Add server (UPnP) discover compatible media
servers when opened, or when the user taps Find servers / Search network.

Discovery uses standard multicast SSDP on the current private IPv4 Wi-Fi subnet,
requests MediaServer, ContentDirectory and ssdp:all, and validates that devices
expose a UPnP ContentDirectory service. It does not sweep addresses or ports,
send discovery data off the LAN, or add servers without user selection.
Non-media UPnP devices are not listed merely because they respond. SMB and FTP
browsing are separate protocols and not implemented by this change. IPv6-only
networks are not yet supported. Manual address entry remains available.

### Apple multicast approval (required for automatic discovery on iOS)

Apple's documentation: https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast

Request the Multicast Networking entitlement for the existing Light Media App ID
using the form linked from Apple's documentation. Explain that the media player
uses SSDP to discover user-owned UPnP/DLNA media libraries on local Wi-Fi while
the user has the library open; the app does not collect a device inventory or
transmit discovery data to a remote service. After approval, enable Multicast
Networking for the exact App ID in Certificates, Identifiers & Profiles, and
ensure the signing profiles include it.

GitHub Actions → Build iPhone app → Run workflow: tick TestFlight and
"Enable multicast (only after Apple approves this App ID)". The workflow then
adds the approved entitlement and compiles the multicast implementation. The
default signed build deliberately does not use multicast, and shows an explicit
manual-entry message. The unsigned CI check compiles the multicast code even
before approval. Never bypass Apple's entitlement requirements.

### Release checklist (not yet an App Store submission)

- Verify discovery on real iPhones with multiple DLNA servers, permission
  allowed/denied, no servers, changed server IP, duplicate responses and manual
  entry; verify the signed archive actually contains the approved entitlement.
- Test IPv6-only networks and decide whether additional discovery support is
  required; do not represent IPv4-only discovery as universal.
- Publish a privacy policy and link it in-app and in App Store Connect; audit
  actual data collection, privacy manifests and required-reason APIs, including
  third-party SDKs. Review the app's broad ATS HTTP exception.
- Audit VLCKit and bundled media rights, provider access and download permissions.
  Ship no unauthorized channels, subscriptions, logos or media; document lawful
  user-provided sources and give reviewers a working licensed demo.
- Provide App Store metadata, support contact, screenshots, age rating, export
  compliance information and review notes. Apple makes the final review decision.

Apple App Review Guidelines: https://developer.apple.com/app-store/review/guidelines/
