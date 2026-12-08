# King Flutter app

Flutter-based prototype for King. It contains the complete demonstration flow:

- create or join a council
- enter with a Supabase anonymous guest session, without registration
- submit an anonymous opinion
- wait for every configured participant, then review an OpenRouter verdict and its rationale
- view the final archived decision

## Run locally

Install Flutter 3.47 or newer with Dart 3.13 or newer (Dart 3.x), then run:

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
still requires its Edge Function to be deployed with Supabase tooling.
Before deploying an update that issues four-character invite codes, apply the
database migrations above, including `20261207061507_short_case_sensitive_invite_codes.sql`.
New rooms get four-character codes after the updated function is deployed.
Previously issued codes still work for their existing rooms.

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
formats), apply `20261207061507_short_case_sensitive_invite_codes.sql`, then
deploy the `server` Edge Function including `invite_codes.ts`. The migration
supports lowercase four-character codes alongside previous formats. Older clients reject four-
character codes as too short. GitHub updates alone do not apply the migration
or deploy the function. The public DB has not been modified.


## Verdict capacity

The server allows one active verdict per room and five active verdicts across
the project. The waiting screen checks an active job every four
seconds without requesting another generation.

OpenRouter output is capped at 6,000 tokens for preprocessing, 1,200 for
selection, and 1,400 for the bilingual explanation. One transient upstream server error
per job can retry its stage. OpenRouter bills separately for usage.


New verdicts are stored in Korean and English. Every participant sees the
version that matches their app language. Earlier records retain their
original text. When there is too little information to decide, KING records
a withheld ruling in the selected king's voice.


## Same-council agenda trial

This experiment keeps the invite code and participants when the host starts
another agenda. The host can open it from a confirmed or cancelled agenda.
Participants viewing the previous result automatically follow the new agenda.
They can also use **Check for Next Agenda** or re-enter with the same code.
Previous agendas stay in history. The next agenda uses the number of
participants carried forward, with a minimum of two.

To try the interface with local sample data, run the dedicated entry point:

```sh
flutter run -d chrome -t tool/agenda_preview.dart
```

Start a new agenda as the host, then switch to the participant and wait
for the new agenda to open. Open history to compare both topics. The trial
keeps its sample data in memory and resets on reload. Its sample verdicts
use no remote backend. To run the real multi-user flow, apply the migrations
and deploy the Edge Function to a test Supabase project.

### Run the real experiment locally

Install Docker, the Supabase CLI, and the Flutter version listed above.
From the repository root, start the local stack:

```sh
supabase start -x studio,realtime,storage-api,imgproxy,mailpit,logflare,vector,supavisor
```

The CLI uses `supabase/config.toml`, applies this branch's migrations to a
local database, and enables anonymous login. Keep production credentials out of this setup.

In a second terminal at the repository root, run
`supabase functions serve server`. To test live AI verdicts, pass
`--env-file .env.agendas.local` and put your `OPENROUTER_API_KEY` in that
untracked file. The host can close an agenda and start another without an
AI key.

With Node.js 22+ installed, run this from the repository root:

```sh
node scripts/run-king-agendas-local.mjs
```

The launcher reads the local URL and public key from `supabase status`,
checks that the Edge Function and agenda migration are present, then opens
the app in Chrome. A plain `flutter run` uses the app's default production
Supabase project, which does not support the experimental agenda endpoints.
If an older local database lacks the migration, run
`supabase migration up --local` from the repository root.

Open the Flutter development URL in a separate browser profile to sign
in as a second guest. One browser tab alone shares the existing guest
session with other tabs in the same profile. To check the HTTP flow directly,
set `SUPABASE_ANON_KEY` to the same local public key and run
`node scripts/test-king-agendas-local.mjs` from the repository root.
The smoke test uses the host's cancellation path and makes no model calls.
