# King Flutter app

Flutter-based prototype for King. It contains the complete demonstration flow:

- create or join a council
- enter with a Supabase anonymous guest session, without registration
- submit an anonymous opinion
- wait for every configured participant, then review an OpenRouter verdict and its rationale
- view the final archived decision

## Run locally

Install Flutter 3.22 or newer, then run:

```sh
cd flutter_app
flutter create . --platforms=android,ios
flutter pub get
flutter run
```

`flutter create` adds the generated Android and iOS runner projects without replacing
the existing `lib/` source.

## Supabase and AI

The app uses Supabase anonymous authentication. Rooms, memberships, opinions,
verdicts, and final records are stored by the connected Supabase Edge Function.
Every room API request verifies the guest JWT, and each guest can submit only
one opinion per room.

When a room is created, the app stores a device-only owner recovery token in
secure storage. If Supabase issues a new anonymous user ID later, joining the
same room from that device restores the owner role without exposing the token
to other participants.

OpenRouter requests run only inside the Supabase Edge Function. Configure
`OPENROUTER_API_KEY` as a server secret; never pass it to Flutter.

```sh
flutter run
```

The connected project URL and public anon key are included as safe client
configuration. They can be overridden for another Supabase project with
`SUPABASE_URL` and `SUPABASE_ANON_KEY` Dart defines.

Anonymous sign-ins must be enabled in Supabase Authentication settings.

## Apply the database schema

The normalized King schema lives in `supabase/migrations`. It creates rooms,
memberships, one anonymous opinion per member, stored verdicts, capacity-safe
room joining, and row-level security for anonymous authenticated users.

```sh
npx supabase@latest link --project-ref rchsglmfecttutixzxht
npx supabase@latest db push
```

## Deploy the Edge Function

Figma publishes the Next.js/Payload site, but the connected Supabase project
still requires its Edge Function to be deployed with Supabase tooling:

```sh
supabase login
supabase functions deploy server --project-ref rchsglmfecttutixzxht
```

Run the command from the repository root. The Flutter client calls the deployed
`server` function at `/functions/v1/server`.

The Supabase CLI loads `supabase/functions/server/index.ts`, which imports the
Figma Make implementation from `index.tsx`. Keep both files when exporting or
copying the project.

## Test the complete LLM flow

From the repository root in PowerShell, set the public Supabase anon key for the
current terminal session and run the integration test:

```powershell
$env:SUPABASE_ANON_KEY="your-public-anon-key"
.\scripts\test-king-flow.ps1
```

If local script execution is restricted, use:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\test-king-flow.ps1
```

The test creates one anonymous user and one test room, stores an opinion,
requests a real OpenRouter verdict, and finalizes the room. It consumes one LLM
request and leaves the test records in Supabase for inspection.

The verdict pipeline treats topics and opinions as untrusted data, flags common
instruction-like phrases, applies equal-weight fairness rules, requests a strict
JSON schema, retries once after a transient or malformed response, and records
the model plus prompt version with each verdict.

## My rooms and saved records

The Flutter home screen has a **회의 기록** button. It opens a dedicated history
screen listing rooms joined by the current Supabase user, newest first, in pages
of 20. The home screen itself does not query or display the room list. Tap an active room to return without an invite code, or a
finalized room to read its saved decision without requesting another AI verdict.
Pull down or use refresh to reload; the list also refreshes after returning to the history screen from a room.
Opening history again reloads the list, including newly created or joined rooms.

The list uses the authenticated Supabase client with an explicit membership
filter and the existing `rooms_select_for_members` / membership RLS policies.
Apply the existing migrations before use. No new migration, Edge Function
endpoint, server secret, or server deployment is required for this feature.
Existing create/join, opinion submission, and finalization flows remain in place.

This is scoped to the current guest user ID. Losing that session or signing in
as a different guest does not recover the previous guest's history. Continuing
with another agenda in the same room is not part of this change.

Run the regression checks with `flutter test test/my_rooms_test.dart`.


## Submission and verdict waiting flow

Submitting an opinion opens a separate **평결 대기** screen. The old **AI 평결
미리보기** action is removed. Creating a room now specifies the required
participant count: all of those participants must join and submit one opinion
before a verdict can be generated, not just the members who happen to have
joined so far. Set this count to the number of people actually participating.

Automatic polling / Realtime is intentionally deferred. On entry and when
**제출 현황 확인** is pressed, the waiting screen reads the latest room. If all
configured participants have submitted, it requests the verdict and navigates
to the result; otherwise it stays waiting without calling AI. Network or AI
errors stay on the waiting screen and can be retried. A saved verdict is reused.
The result screen itself never starts an AI request.

The Edge Function independently checks membership and per-member submissions,
returns `409 WAITING_FOR_OPINIONS` for incomplete rooms, and rejects opinion
submissions after a verdict already exists. This backend protection requires
redeploying `server`; updating Flutter or merging the PR alone does not deploy it.
No DB migration is required. Deploy both `index.ts` and the files it imports,
including `readiness.ts`, using the existing Supabase deployment command.

Regression checks (no production DB or real OpenRouter calls):

```sh
cd flutter_app
flutter test
cd ../supabase/functions/server
npx --yes deno task test
```

Existing verdicts created before this fix are not deleted or regenerated.
Use a new room when validating that every opinion was included.

## Short invitation codes

New rooms use four lowercase letters and digits, such as `ab7x`, with no
`KING-` prefix. Uppercase input for these four-character codes is accepted and
normalized to lowercase. The join screen explains this in Korean and English.
Ambiguous characters (`0`, `1`, lowercase `l`/`o`) are excluded from generation.
Existing `KING-ABC` codes keep their case-insensitive behavior; previous mixed-
case six-character codes keep exact-case lookup and recovery keys. Existing
rooms and invitation codes are not rewritten.

Deployment order: distribute the updated Flutter client (which accepts all
formats), apply `20261127000000_short_case_sensitive_invite_codes.sql`, then
deploy the `server` Edge Function including `invite_codes.ts`. The migration
supports lowercase four-character codes alongside previous formats. Older clients reject four-
character codes as too short. GitHub updates alone do not apply the migration
or deploy the function. The public DB has not been modified.

## Request and recovery safety

Room loads and mutations are scoped to the active controller context. Returning
to a new task or opening another room invalidates old responses, including their
error and busy-state updates. Opinion writes with a lost acknowledgement are
reconciled using a room read before the app treats the operation as failed.
Ordinary HTTP requests have a 30-second deadline, verdict requests 180 seconds;
a timeout does not undo work already committed by the server. The waiting screen
can check for a saved result before retrying. Unicode opinion limits count code
points consistently in Flutter, the Edge Function and PostgreSQL.

Apply `20261202000000_safe_room_recovery.sql` and
`20261202010000_verdict_generation_lease.sql` and
`20261202020000_atomic_opinion_submission.sql` before deploying this server.
Recovery replaces a newly issued guest's old owner seat and transfers the
opinion's author link without changing its ID, content or timestamp. If the
recovering user is already a member, both members/opinions remain intact.
Opinion insertion rechecks membership under the same room row lock, preventing
a request from an old owner from inserting after recovery. Existing over-capacity rooms are not automatically pruned: do not guess which
historical members or opinions to delete.

AI generation uses a server-only database lease across Edge Function instances.
Concurrent requests receive `VERDICT_IN_PROGRESS`; they can check the status
again to read the saved result. Failures release the lease, and an interrupted
worker's lease expires after five minutes. Token-fenced completion prevents an
expired worker from saving a verdict or releasing a newer worker's lease.

Regression checks: `flutter test`, the existing Deno test task, and
`supabase/tests/user_action_recovery.sql` in a disposable migrated test database.
The SQL test rolls back its fixtures and checks recovery data preservation,
lease contention/expiry, stale workers, retries and RPC access permissions.
