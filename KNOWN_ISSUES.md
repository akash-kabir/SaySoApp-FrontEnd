# Open release risks

- Group confirmation tests cover local reconciliation only. History reconciliation currently reads the latest 50 messages. Older cached duplicates may remain.
- Existing memberships with missing wrapped keys need creator renewal. Reinstalling without the original private key cannot recover historical keys. The cryptography has not been independently audited.
- Creator-only membership changes and version checks require the new server and updated clients. Voluntary departures pause sends until creator renewal. Contacts-only invitations are declined because there is no persisted server contact graph. Historical wrapped keys grow with rotations.
- Android device gates are integrated. Physical biometric authentication and locked notification routes need device testing. Lock preferences stay on the device. Android system notifications are separate from in-app preview redaction.
- Export a backup before changing signing keys or uninstalling the app. Uninstallation can erase local history and private keys.
