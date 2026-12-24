# Privacy and network behavior

speedwidget-blood has no account, analytics, advertising, hosted backend, public-IP lookup, geolocation lookup, or third-party measurement endpoint.

## Network traffic

- A manually requested full test invokes Apple’s `/usr/bin/networkQuality -c -M 30` against its default Apple measurement service. It intentionally uses available bandwidth and may transfer substantial data. The independent 45-second watchdog is not a byte cap. Full tests never run automatically.
- Background reachability opens a bare TCP connection to `mensura.cdn-apple.com:443`, then closes it. It does not send an HTTP request or negotiate TLS. The approximate 250-byte-per-attempt estimate excludes DNS and OS overhead and is not an estimate of full-test traffic.
- Developer-only endpoint/executable overrides are explicit environment variables prefixed `SPEEDWIDGET_BLOOD_`. The integration suite uses loopback plus local fake executables, not the Apple throughput service.

Apple and the network/DNS providers involved can observe connections to those measurement destinations. The application does not claim that measurements are anonymous to those providers.

## Local data

Connection/interface details, Wi-Fi radio statistics when available, gateway, test metrics, timestamps, connection events and diagnostic messages stay in `~/Library/Application Support/speedwidget-blood/` (or the explicit developer override). The app does not ask for location/SSID access and does not retrieve SSID, public IP or server location.

History and events retain seven days. Diagnostics are bounded. An optional supplemental import may physically retain its original seven-day snapshot until the next import, while readers exclude rows beyond retention; deleting `import.json` removes that supplemental snapshot. Status is atomically replaced, not remotely synchronized. CLI request/response files are local and normally cleaned by their requesting process.

Source import is explicit, read-only and limited to recognized history/events. It never changes the original app’s files or copies login settings, executable paths, live status or pending requests. The rewritten app has a separate identity, CLI, storage directory and login registration.

## Permissions and distribution

The local app is unsandboxed to invoke Apple’s system command and access local network/OS APIs. No administrator privileges are requested. Open at Login is opt-in and controlled through macOS’s Service Management API; approval may be required. Building does not install the app or change login preferences.

There is no automatic update or remote control service. Software in the same local account can already read/change the user’s application-support files; those files are not an authentication boundary against malicious software running as that user.
