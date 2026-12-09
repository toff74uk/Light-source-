# Light-source-
Where things began


## iPhone UPnP discovery (3.14)

Open Settings → Add server (UPnP) or ＋ Server from My Music / My Videos. The page automatically searches the current private IPv4 Wi-Fi network. Allow iOS Local Network access; use Search network to retry after granting permission. Tap a found server to save it. Manual entry and existing saved servers remain available.

The default build uses unicast SSDP on the local subnet (at most 253 other addresses), followed, if none are found, by the Synology Media Server HTTP description endpoint on port 50001. Some devices only answer multicast, IPv6-only networks and servers outside the current /24 are not covered by the default build. No remote ranges, credentials, redirects or non-media devices are used for discovery. DLNA must be enabled on the NAS.

Optional standard multicast SSDP: Apple requires approval for the multicast networking entitlement (https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.networking.multicast). After Apple approves the app identifier and its provisioning profile includes the entitlement, build with CODE_SIGN_ENTITLEMENTS=ci/Multicast.entitlements and SWIFT_ACTIVE_COMPILATION_CONDITIONS=LIGHTMEDIA_MULTICAST. Keep these settings off for the default signed build until approval is confirmed. The multicast build tries multicast first and falls back to unicast when no location is found.

On-device verification: join the NAS Wi-Fi, grant Local Network access, open Add server, confirm the server name appears, tap to save, browse My Music and My Videos, rescan and confirm no duplicates, and verify manual entry still works when discovery finds nothing.
