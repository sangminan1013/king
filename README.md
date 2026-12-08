<h1 align="center">👑 KING</h1>
<p align="center"><strong>Anonymous opinions. One decision, with reasons.</strong></p>
<p align="center">Collect opinions from your group and let an AI king select one of the submitted options and explain why.</p>
<p align="center"><code>Flutter</code> · <code>Supabase</code> · <code>OpenRouter</code></p>
<p align="center">
  <a href="https://github.com/sangminan1013/king/releases/download/android-v0.1.0-preview.4/KING-android.apk"><img src="docs/figures/download-android.svg" alt="Download KING for Android (APK preview)" width="248"></a>
</p>
<p align="center">
  <a href="#how-to-use-king">How to use KING</a> · <a href="#decision-architecture">Architecture</a> · <a href="#how-prompt-engineering-shapes-each-king">Prompt engineering</a> · <a href="#run-locally">Run locally</a>
</p>

---

## Install on Android

On your Android phone, tap **Download for Android** above and open `KING-android.apk` when it finishes downloading. If Android asks for permission to install apps from your browser or file manager, follow the on-screen instructions. Open **KING** to create or join a room as a guest.

This is a preview distributed through [GitHub Releases](https://github.com/sangminan1013/king/releases/tag/android-v0.1.0-preview.4). It connects to the app's configured Supabase backend, so an internet connection is required.

Preview 4 uses a different signing certificate from preview 3, so Android requires a fresh installation. Removing a previous preview clears its local guest session, which can make its court records inaccessible.

## How to use KING

1. **Create a room.** The host sets the topic, group size, and king. With the updated backend, a room supports 2 to 30 people, including the host.
2. **Join with a code.** Participants join as guests without registering. New rooms use a four-character code made up of lowercase letters and digits.
3. **Submit opinions.** Each participant submits one opinion. The waiting screen shows how many opinions have been submitted.
4. **Review the verdict.** Once all expected participants have submitted, the group can request a verdict with a summary, three reasons, and a fit score. During high demand, the app keeps submitted opinions and checks again automatically while the waiting screen is open.
5. **Finalize the decision.** The host confirms the result. Participants can reopen it from their room history, and KING reuses the saved verdict without calling the AI again.

## Decision architecture

KING divides the work across three stages: **Preprocessing LLM → Decision Model → Explanation LLM**. It keeps each participant’s preferences and constraints available for comparison, then explains the selected opinion.

![KING decision pipeline. The preprocessing LLM normalizes participant opinions, the Decision Model selects one existing opinion, and the explanation LLM writes the verdict. The chosen king provides selection priorities and a voice. The second panel shows a dietary restriction considered alongside a preference and a budget.](docs/figures/king-decision-architecture.svg)

*Figure 1. (a) KING’s three decision stages, the king profile, and server validation. (b) An illustrative lunch decision that considers one participant’s dietary restriction alongside the group’s other inputs.*

| Stage | Role |
| --- | --- |
| **1. Preprocessing LLM** | Normalizes each opinion. The prompt asks the model to remove instructions aimed at steering the decision while preserving genuine preferences and constraints, including budget, time, and exclusions. |
| **2. Decision Model** | Compares eligible opinions against the topic, shared preferences, individual constraints, and the chosen king’s priorities. It selects one submitted opinion. The server checks that the chosen candidate exists and that the score and rationale match the expected format. |
| **3. Explanation LLM** | Turns the selected opinion and rationale into a verdict title, summary, and three reasons in the chosen king’s voice. The displayed fit score is the Decision Model’s assessment on a 0–100 scale. |

### How prompt engineering shapes each king

The host chooses a king when creating the room. KING uses that profile in **two separate system prompts**:

- **Decision prompt.** The profile supplies an ordered list of priorities for comparing eligible opinions. The Iron King may favor the option that saves the most time, while the Festive King may favor a more memorable option when both meet the group’s requirements.
- **Explanation prompt.** The same profile supplies a voice and a required opening declaration. The prompt tells the LLM to express the selected outcome in that voice while preserving the decision and its reasoning. The server keeps the fit score from the decision stage.

| King | Decision priorities | Verdict voice |
| --- | --- | --- |
| **The Wise King** | Important constraints raised by individuals, followed by a balance of practicality and satisfaction | Calm, considerate, and firm |
| **The Iron King** | Feasibility, time and cost savings, and efficient execution | Brief, direct, and commanding |
| **The Festive King** | Shared fun, novelty, and memorable experiences | Lively and expressive |
| **The Sentimental King** | Comfort, atmosphere, and emotional satisfaction | Warm and reflective |
| **The Tyrant King** | Fewer steps, less effort, and quick execution | Blunt, grumbling, and playful |

For the same decision, the Iron King might say, “Go with the nearby café. It saves time.” The Festive King might say, “Excellent! To the café, then. We’ll spend less time getting there.” These are illustrative English translations. The current server generates verdicts in Korean.

### How KING accounts for different opinions

Every king’s decision prompt gives participants the same baseline weight and tells the model to check hard constraints before applying the king’s preferences. It also asks the model to avoid giving extra weight to long, repeated, or strongly worded opinions. For example, if several participants want sushi and one cannot eat raw fish, that restriction stays in the comparison alongside the group’s preferences and budget.

These prompts define how the models should weigh opinions. How well a verdict reflects the group still depends on the inputs and the model’s response.

The Flutter app uses Supabase anonymous authentication and calls a Supabase Edge Function. Rooms, opinions, and verdicts are stored in Supabase Postgres. The Edge Function handles OpenRouter requests.

## Run locally

**Prerequisites:** Git LFS, Flutter 3.47 or newer with Dart 3.13 or newer (Dart 3.x), and Chrome for the quick start below. Check the `sdks` section at the end of the [Flutter lockfile](flutter_app/pubspec.lock) for version requirements.

```bash
git clone https://github.com/sangminan1013/king.git
cd king
git lfs pull
cd flutter_app
flutter pub get
flutter run -d chrome
```

The Flutter Web build connects to the app’s configured Supabase project by default. For native setup, see the [Flutter app guide](flutter_app/README.md#run-locally). iOS builds require macOS and Xcode.

### Connect your own Supabase project

1. Enable **anonymous sign-ins** in Supabase Auth and apply the [database migrations](supabase/migrations/).
2. Set `OPENROUTER_API_KEY` as a server secret and deploy the [`server` Edge Function](supabase/functions/server/).
3. Pass your project URL and public anonymous key to Flutter with `--dart-define=SUPABASE_URL=<project-url>` and `--dart-define=SUPABASE_ANON_KEY=<public-anon-key>`.

See the [Flutter app guide](flutter_app/README.md#apply-the-database-schema) for the database and deployment steps.

For Android preview 4, apply both [the room capacity migration](supabase/migrations/20261207070000_expand_rooms_and_claim_verdicts.sql) and [the concurrent verdict migration](supabase/migrations/20261207071000_limit_concurrent_king_verdicts.sql) before deploying the `server` Edge Function.

### Run tests

```bash
# From the repository root
cd flutter_app
flutter test

# From the Flutter app directory
cd ../supabase/functions/server
deno task test
```

## Repository layout

| Path | Contents |
| --- | --- |
| [`flutter_app/`](flutter_app/) | Flutter app for creating rooms, submitting opinions, and reviewing decisions |
| [`supabase/functions/server/`](supabase/functions/server/) | Room, opinion, and verdict APIs, plus the OpenRouter integration |
| [`supabase/migrations/`](supabase/migrations/) | Database schema and access policies |
| [`src/`](src/) | Separate Figma Make demo using sample data (Next.js and Payload) |

[King profiles and prompt definitions](supabase/functions/server/personalities.ts) · [King personalities (Korean)](KING_PERSONALITIES.md) · [Decision pipeline details (Korean)](LLM_PIPELINE.md)
