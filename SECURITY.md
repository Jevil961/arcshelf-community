# Security reports

Please use GitHub private vulnerability reporting for issues that could expose files, execute scripts outside the sandbox, replace updates or bypass plugin trust. Do not attach secrets or copyrighted content to public issues.

The reader starts with no content sources. JSON rule scripts run in an unexported Android isolated process with no Java class bridge or network/file functions, bounded input/output, instruction deadlines and process timeout recovery. User-imported APKs are independent Android apps and must be trusted separately. No client can guarantee immunity from reverse engineering or a compromised Android OS.

Official update manifests use Ed25519 and the APK hash; Android also enforces package/signature continuity. Repository publisher signatures and plugin author certificates are separate checks. No HMAC/shared secret is embedded in the community host. Updates never block local reading.
