# Light Media for iOS

## 3.17 · iPhone playback and saved folders

The top settings row matches Light Retro. Open Appearance, Profiles, Customise browsing, Screensaver or Folder setup in the same order. The next three tiles cover playback, your account and watch history. Updates and About are last. Save & Exit returns to the previous section if it is still visible.

Appearance uses the same swatches as Light Retro. It previews the theme, suggests clearer text and lets you move the navigation to the right for left-handed use. Save commits the draft. Cancel discards it. Screensaver timing applies immediately. A Media profile is still a saved copy of your preferences. Loading one does not change your provider login.


* **Saved folders.** In My Music or My Videos, open a UPnP folder and use Folders to save it. Choose a different start folder in each section. A saved location opens directly without waiting for multicast discovery. If a server moves, reconnect it. This works with an existing server even when discovery is unavailable.
* **Music queue.** Hold a track, choose Play from here, then Queue to jump to another track, shuffle or repeat. The list follows the loaded, filtered folder in server order. Load additional pages first if you want to include them. Previous restarts after three seconds. The queue lasts for this session. A single tap still plays one item.
* **Player.** Turn the phone upright during playback for a separate title row, a wide scrubber and a centred play button. Live TV puts channel controls near the bottom. Music keeps the transport visible. Browsing and the guide stay in landscape. Double-tap the left or right side of seekable media to jump back or ahead. Change the ten-second default in Settings → Playback. Double-tap the centre to pause or resume. In live TV the whole surface toggles play/pause on a double tap. A single tap still shows controls. Preview and full screen share the same player.
* **Compatibility.** Automatic mode chooses between AVPlayer and the existing MobileVLCKit. It can retry a compatible alternate engine or the provider's other live format after a failure. Automatic recovery is bounded. Manual selection is per item. The route under the title identifies the engine and the file or stream type, not the detected video codec. Use playback settings for details or a manual switch. Audio and subtitle timing adjustments are available under VLC. For servers offering multiple resources, hold the file for alternatives.
* Seeking depends on source support. The app does not transcode or remove DRM. Remote servers, device hardware, bandwidth and individual tracks can still limit playback. Existing provider logins, multicast entitlement settings and Apple signing choices are unchanged.

Before release, try a seekable MP4, a multi-track MKV, an HLS channel and a multi-page NAS album on a real phone. Check preview handoff, seeking, interruptions, unplugging headphones, locked-screen queue playback and disconnect/reconnect. Test saved-folder recovery after a server restart and confirm that switching between videos and music keeps each location independent.

## Network media discovery (3.16)

Bonjour discovery is available without the multicast entitlement for the declared
SMB, FTP and UPnP service types. Open My Music, My Videos or Settings → Folder setup to see advertised services by protocol and hostname. Only services
actually advertised via Bonjour are found; not every SMB, FTP or DLNA server
advertises itself. Bonjour uses Apple's system Network.framework browsing and
DNS-SD resolution, not host scanning. No credentials are read from TXT records.

SMB/FTP entries support entering a known guest/anonymous file URL for playback
through the existing VLCKit player. This is not full share/folder browsing or
password-protected access. Do not enter credentials in URLs. FTP is unencrypted;
prefer SMB or UPnP on a trusted LAN. Real-device playback and discovery tests are
required before release. Bonjour-advertised UPnP endpoints can be tried on
selection; ordinary DLNA discovery still requires multicast approval.

### UPnP SSDP discovery

My Music, My Videos and Settings → Add server (UPnP) discover compatible media
servers when opened, or when the user taps Find servers / Search network.

Discovery uses standard multicast SSDP on the current private IPv4 Wi-Fi subnet,
requests MediaServer, ContentDirectory and ssdp:all, and validates that devices
expose a UPnP ContentDirectory service. It does not sweep addresses or ports,
send discovery data off the LAN, or add servers without user selection.
Non-media UPnP devices are not listed merely because they respond. SSDP discovery
is currently IPv4-only. Manual UPnP address entry remains available.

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
default signed build deliberately does not use raw SSDP multicast; Bonjour
discovery and manual connections remain available. The unsigned CI check compiles the multicast code even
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
