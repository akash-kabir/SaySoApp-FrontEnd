# SaySo messaging

## Frontend layout

- `lib/core/router` handles navigation. `lib/core/theme` contains the adaptive app theme, the dark authentication theme and Pip presets. Use `context.colors` for colours that follow appearance settings.
- `lib/features` groups authentication, onboarding, contacts, chat state and Pip. Top-level pages live in `lib/screens`.
- `lib/components/chat` contains shared conversation UI. `lib/shared/widgets` includes the custom photo picker.
- `lib/services` handles storage, backups, networking, notifications, media and analytics. The platform notification package lives in `packages/sayso_notifications`.
- Run `dart analyze` and `flutter test` from the frontend directory. Generated output belongs under `build/`.

## Account sign-in and recovery

For a PIN-protected account, the first successful identity check returns HTTP 202 with an opaque ten-minute challenge. The client presents LoginPinScreen before saving tokens. The server issues the session only after PIN verification or a verified email reset. Existing sessions use normal refresh. Passkey registration requires an authenticated account.

Recovery uses the previously verified account address and a five-minute email code. No client-supplied destination is accepted. The account has five PIN attempts per 15 minutes. Reset verification uses a separate attempt limit. An email address saved before the migration starts unverified. Link it using an email code or sign in through a verified email identity before relying on recovery.

## Group messaging

Flutter uses Riverpod, Hive and secure storage. The Go Fiber service on Render uses PostgreSQL, Redis, FCM and R2. Pushing backend main triggers deployment.

Groups use a temporary client ID until the server returns a canonical ID. Match confirmations by group and client ID. History must match the current sender before reconciling. Persist the canonical ID for later reactions and unsend.

The creator generates a fresh symmetric key on add, removal or manual renewal. Each remaining member gets a separate encrypted copy, including the creator. Flutter uses the creator's public key to unwrap. The Go backend checks creator and admin status, recipient coverage, envelope framing and expected version under a group row lock. It cannot inspect the key material or prove freshness. Group sends use the same lock. Unversioned messages belong to version 1.

Members may leave. This clears the remaining members' current envelopes and pauses sending until the creator renews the key in Group Info. The creator cannot leave without ownership transfer, which is not implemented. Each membership retains historical wrapped keys for offline recovery. New memberships start without this archive, and server history begins at join time. A departing user may retain messages and keys already received.

The Go backend applies numbered migrations from `internal/database` at startup. Update all test clients before rotating existing groups. Earlier clients do not understand versioned keys. Updated clients check rotation_supported before submitting membership changes.

## Direct messages and backups

The server clears the encrypted message body on delivery acknowledgement and retains receipt metadata. Local history is stored on the device. Users can export an encrypted backup file and restore it with the backup password or recovery key.
