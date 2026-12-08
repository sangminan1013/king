# KING 앱 QA 보고서

2026-12-07 · `work/main-edits` · 기준 커밋 `7c61273`

## 여러 방의 동시 판결 요청

방 30개를 각각 만들고 독립 게스트 60명으로 의견을 제출한 뒤, 방당 판결 요청 1건을 동시에 보냈다. 실제 Edge Function 라우트를 실행했고 Supabase HTTP 응답과 OpenRouter 모델 응답은 테스트용으로 대체했다.

- **동시 상한**. DB를 통해 여러 Edge Function 인스턴스에 방 단위 상한 2개를 적용한다. 가득 차면 서버는 HTTP 503과 `Retry-After`를 반환하고, 앱은 의견이 저장됐다는 대기 안내를 표시한다. 사용자가 판결 대기 화면을 열어 두면 서버가 안내한 시간 이후에 자동 확인한다. 상한은 환경별 `KING_MAX_ACTIVE_VERDICTS`로 설정한다.
- **공급자 429**. 테스트에서 OpenRouter가 `Retry-After: 17`과 함께 429를 반환했다. 실패한 파이프라인을 즉시 재실행하지 않았고, 대기 중 새 방의 모델 호출도 차단했다. 재시도 후에는 30개 방 모두 각자 저장된 판결을 조회했다. [Edge Function 결과](qa/artifacts/edge-multi-room-load.json) · [로컬 PostgreSQL 상한·대기 검증](qa/artifacts/postgres-multi-room-load.json).
- **운영 검증 범위**. 기본 상한 2개는 로컬에서 확인한 보수적 초기값이다. 실제 OpenRouter 계정·모델의 처리량과 대기 시간 목표는 별도 테스트 프로젝트에서 측정해야 한다. [OpenRouter 오류·재시도 가이드](https://learn.openrouter.ai/courses/first-request/when-a-request-fails).
- **앱 대기 화면**. 모의 혼잡 응답을 받으면 제출 의견이 저장됐다는 대기 안내를 표시한다. 지정 대기 시간 전에는 수동 재시도를 막고, 화면이 활성 상태라면 결과를 자동으로 확인한다. 화면을 나가면 예약된 확인을 취소한다. [혼잡 안내](qa/artifacts/screenshots/web-390-capacity-14a-capacity-waiting.png) · [자동으로 열린 결과](qa/artifacts/screenshots/web-390-capacity-14b-capacity-automatic-verdict.png).

이 변경을 배포할 때는 [동시 판결 제한 마이그레이션](supabase/migrations/20261207071000_limit_concurrent_king_verdicts.sql)을 포함해 DB를 먼저 업데이트하고 Edge Function을 배포한다.

## 후속 수정과 30명 검증

방장 1명을 포함해 방 정원을 2~30명으로 확대했다. Flutter 입력 한도, Edge Function, DB 정원 검사와 판결의 선택 번호 범위를 함께 맞췄다.

| 항목 | 수정 |
| --- | --- |
| KING-001 | 방 화면이 활성 상태일 때 제출 수와 종료 상태를 갱신한다. 앱 복귀 시에도 확인한다. |
| KING-002 | WarGreymon 대사 팝업이 이미 고른 왕을 바꾸지 않는다. |
| KING-003 | 같은 게스트의 같은 방에서 미제출 초안을 복원한다. 초안은 현재 앱 세션의 메모리에 유지한다. |
| KING-004 | 화면 이동 뒤 새 방 작업에 별도 요청 상태를 적용하고, 이전 요청의 늦은 응답이 현재 화면을 덮어쓰지 않게 했다. 진행 중인 방 생성이 완료되면 기록에서 열 수 있다. |
| KING-005 | 게스트 기록 접근이 종료된다는 경고를 표시하고, 확인을 받아 로그아웃한다. |
| KING-S01 | 판결 언어를 방장의 방 생성 시 언어로 기록하고 서버 프롬프트에 전달한다. 기존 방은 한국어 설정으로 유지된다. |
| KING-S02 | DB에서 방별 판결 생성 권한을 한 요청에 부여한다. 나머지 요청은 기존 결과를 읽거나 생성 중 응답을 받는다. 만료된 권한으로 판결을 저장할 수 없다. |
| KING-S03 | 일반 방 요청과 기록 조회에 15초 제한을 적용했다. 판결 요청은 모델 처리 시간을 고려해 별도의 제한을 둔다. |

- **30개 Flutter UI 세션**. 브라우저별 독립 게스트로 한 방에 참여해 모두 의견을 제출하고 같은 로컬 판결을 확인했다. 방장 확정과 마지막 참여자의 기록 재조회까지 완료했다. [실행 결과](qa/artifacts/web-ui-load-30.json) · [확정된 기록](qa/artifacts/screenshots/web-ui-load-30-record.png).
- **2·12·30명 로컬 PostgreSQL**. 저장소의 마이그레이션을 적용한 단일 로컬 엔진에서 정원 초과 1건, 참가자당 중복 의견 1건, 만료된 권한으로 시도한 판결 저장을 거부했다. 정원마다 판결 생성 권한을 한 요청에 부여했다. [SQL 검증 결과](qa/artifacts/postgres-room-load.json).
- **Edge Function 회귀**. 30명이 동시에 판결을 요청했을 때 하나의 파이프라인이 실행됐고, 모든 요청자가 같은 판결을 조회했다. 비대칭 공개 키로 JWT 서명을 검증하고 변조된 서명은 거부했다.
- **요청 제한 시간**. 입장 응답을 18.5초 지연했을 때 약 15초 뒤 오류 메시지와 활성화된 입장 버튼이 표시됐다. 재시도 요청은 서버에서 처리됐다. [화면과 시간 로그](qa/artifacts/web-390-fixed-timeout.json).
- **수정 회귀 확인**. Pixel 8 Android 에뮬레이터 2대와 독립 Chromium 세션에서 제출 현황 갱신, 왕 선택 유지, 초안 복원, 종료 상태 전달 및 지연 중 새 방 작업을 재검증했다. Chromium에서 로그아웃 확인과 취소도 확인했다. [Android 재검증](qa/artifacts/android-adb-fixed-steps.json) · [웹 재검증](qa/artifacts/web-390-fixed-steps.json) · [로그아웃 확인](qa/artifacts/web-390-fixed-settings.json).
- **배포 검증 범위**. 브라우저와 에뮬레이터는 로컬 QA 서버를 사용했다. 실제 기기 30대, Supabase 호스팅 프로젝트의 부하 및 실제 OpenRouter 응답은 미검증이다. 테스트 프로젝트 적용 시 [DB 마이그레이션](supabase/migrations/20261207070000_expand_rooms_and_claim_verdicts.sql)을 먼저 적용한 후 Edge Function과 새 앱을 배포한다. 같은 Wi-Fi의 신규 익명 로그인은 Supabase Auth의 IP당 기본 30회/시간 제한을 확인한다. [Supabase Auth 제한](https://supabase.com/docs/guides/auth/rate-limits).

## 최초 QA 범위와 환경

- `flutter_app/`은 Flutter/Dart 앱이다. 익명 로그인은 Supabase Auth, 방·의견·판결은 Supabase Edge Function, 기록 목록은 Supabase PostgREST를 사용한다. 앱 UI는 영어와 한국어 ARB를 사용한다.
- `supabase/`에는 PostgreSQL 마이그레이션과 Deno/TypeScript Hono Edge Function이 있다. 판결 생성은 Edge Function에서 OpenRouter를 호출한다.
- 루트 웹 프로젝트는 Next.js, React, Payload CMS 기반이다. 이 보고서의 웹 테스트 대상은 **동일한 Flutter 앱의 웹 빌드**다.
- Flutter 3.47.5 / Dart 3.13.4로 웹 빌드와 Android 디버그 APK를 생성했다. Chromium의 두 독립 사용자 세션에서 390px와 320px 폭을 사용했다. Pixel 8 AVD 두 대(Android 17/API 37)에서 서로 다른 게스트로 로그인해 방 생성·입장, 의견 제출, 판결 대기·재시도, 역할 구분, 방장 확정 및 양쪽의 기록 재조회를 실행했다.
- Midscene Android SDK 1.19.0으로 에뮬레이터 연결, 앱 실행 및 스크린샷을 수행했다. UI 위치는 Android 접근성 트리에서 읽고 ADB 입력으로 조작했다. 웹에서는 Playwright로 실제 UI를 조작했다. Midscene 비전 모델 키가 없는 상태에서 AI 기반 탐색은 미실행이다.
- 로컬 QA 서버가 익명 인증, 방 요청과 판결 응답을 제공했다. 방과 기록은 메모리에 저장했다. 기록 재조회와 화면 동기화는 실제 Flutter 앱에서 검증했다. 실제 Supabase DB/RLS, OpenRouter 생성·과금 및 운영 배포 상태는 미검증이다.
- 기존 Flutter 회귀 테스트 38개가 통과했다. 앱 기능 코드와 디자인은 변경하지 않았다.

공식 문서 [Midscene Android SDK](https://www.midscenejs.com/sdk/android) · [독립 실행 스크립트](https://www.midscenejs.com/sdk/standalone) · [모델 API 키](https://www.midscenejs.com/model-api-setup).

## 재현된 오류

### KING-001 · 참여 화면의 다른 사용자 제출 현황과 종료 상태가 갱신되지 않음

- **심각도** Medium
- **발생 화면** 참여자의 방 화면
- **재현 절차** 방장과 일반 참여자가 같은 방에 들어간다. 일반 참여자는 의견 입력 화면을 유지한다. 방장이 의견을 제출한다. 별도 방에서 방장이 `End Council`을 확정한 뒤 일반 참여자가 의견 입력 화면을 유지하는 경로도 실행한다.
- **예상 동작** 제출 수가 갱신되거나 화면에서 새로고침할 수 있다. 방이 종료되면 의견 입력 및 제출을 중단하고 종료 상태를 표시한다.
- **실제 동작** 방장 화면은 `1 of 2`인데 일반 참여자 화면은 `0 / 2`를 표시한다. 방장 종료 후에도 일반 참여자 화면은 `Accepting petitions`를 표시하며 입력·제출을 허용한다. 제출을 시도해 서버가 409를 반환한 뒤 종료 상태로 바뀐다. Android와 320px·390px 웹에서 재현했다.
- **근거** [방장 1/2](qa/artifacts/screenshots/web-390-10-submit-host-twice.png) · [참여자 0/2](qa/artifacts/screenshots/web-390-11-room-stale-before-submit.png) · [Android 참여자 0/2](qa/artifacts/screenshots/android-adb-11-room-stale-before-submit.png) · [종료 후 참여 화면](qa/artifacts/screenshots/web-390-24-guest-stale-after-end.png) · [제출 시도 후 종료 안내](qa/artifacts/screenshots/web-390-25-submit-after-end.png). 실행 로그 390px `10–11`, `23–25` 및 Android `10–11`.
- **관련 코드와 원인** [room_screen.dart:24](flutter_app/lib/src/screens/room_screen.dart#L24)는 화면 진입 시 한 번만 원격 상태를 읽는다. [king_controller.dart:126](flutter_app/lib/src/controller/king_controller.dart#L126)은 종료된 방에 대한 제출 오류를 받은 뒤에야 다시 조회한다.
- **권장 수정** 참여 화면이 활성 상태일 때 제한된 주기로 상태를 갱신하거나 변경 이벤트를 구독한다. 복귀 시에도 갱신하고, 종료 응답을 받은 즉시 작성 폼을 닫는다. 연결 실패 시 수동 새로고침을 제공한다.

### KING-002 · WarGreymon 팝업을 닫아도 이미 선택한 왕이 바뀜

- **심각도** Medium
- **발생 화면** 방 생성의 `Choose Your King`
- **재현 절차** `The Iron King`을 선택한다. `WarGreymon`을 누르고 대사 팝업에서 `Close`를 누른다. 방을 생성한다.
- **예상 동작** 팝업을 닫으면 직전 선택인 `The Iron King`이 유지된다. 선택을 바꾸는 UI라면 실제로 어떤 왕이 적용되는지 명확히 표시한다.
- **실제 동작** 팝업을 열자마자 `The Wise King`으로 바뀌고 팝업을 닫아도 유지된다. 이후 판결 화면에 `THE WISE KING`이 표시됐다.
- **근거** [팝업과 뒤에서 바뀐 선택](qa/artifacts/screenshots/web-390-06b-king-popup.png) · [팝업을 닫은 뒤](qa/artifacts/screenshots/web-390-06b-king-selection.png) · [Android 결과에 표시된 왕](qa/artifacts/screenshots/android-adb-15-host-verdict.png). 실행 로그 390px, 320px 및 Android `06b`의 `before`와 `after`.
- **관련 코드와 원인** [create_room_screen.dart:35](flutter_app/lib/src/screens/create_room_screen.dart#L35)의 `showWarGreymon`이 팝업을 열기 전에 `selectKing(KingPersonality.wise)`를 실행한다.
- **권장 수정** 대사 미리 보기에는 현재 선택 상태를 변경하는 호출을 제거한다.

### KING-003 · 나가기 전에 작성한 미제출 의견이 예고 없이 사라짐

- **심각도** Low
- **발생 화면** 의견 입력, 초대 코드 재입장
- **재현 절차** 방에 입장해 의견을 입력한다. 제출 전에 상단 뒤로 가기를 누른다. 같은 코드로 동일한 방에 다시 입장한다.
- **예상 동작** 초안을 복원하거나, 뒤로 나갈 때 미제출 내용이 사라진다고 알려 실수로 버리는 일을 방지한다.
- **실제 동작** 입력한 의견이 경고 없이 사라진다. 계정·방은 그대로이며 다시 입력해야 한다.
- **근거** [입력한 초안](qa/artifacts/screenshots/web-390-21-draft-focused.png) · [Android 복귀 시 유지된 초안](qa/artifacts/screenshots/android-adb-21-draft-resumed.png) · [Android 재입장 후 빈 입력란](qa/artifacts/screenshots/android-adb-22-reenter-by-code.png). 실행 로그 390px, 320px 및 Android `21–22`.
- **관련 코드와 원인** [royal_widgets.dart:93](flutter_app/lib/src/widgets/royal_widgets.dart#L93)는 이탈 확인 없이 뒤로 이동하고, [home_screen.dart:54](flutter_app/lib/src/screens/home_screen.dart#L54)는 참여 화면을 열기 전에 공유 컨트롤러를 초기화한다. [king_controller.dart:215](flutter_app/lib/src/controller/king_controller.dart#L215)에서 의견 문자열이 비워진다.
- **권장 수정** 제출 전 의견을 세션·방 단위의 로컬 초안으로 유지하거나 변경된 폼을 떠날 때 확인을 요청한다.

### KING-004 · 방 생성 중 나가면 다른 방의 입장 버튼이 잠기고 잘못된 로딩 문구가 표시됨

- **심각도** Medium
- **발생 화면** 방 생성 → 홈 → 초대 코드 입장
- **재현 절차** 방 생성 응답을 8초 지연한다. `Convene a Court`를 누르고 응답 전 상단 홈 버튼을 누른다. `Enter the Royal Court`를 열고 유효한 코드를 입력한다. 입장 버튼을 누르지 않은 상태에서 화면과 서버 요청을 확인한다.
- **예상 동작** 방 생성이 백그라운드에서 진행 중이라면 그 상태를 정확히 표시하고 별도 입장 작업을 시작할 수 있어야 한다. 이탈 시 생성 처리 여부도 예측할 수 있어야 한다.
- **실제 동작** 입장 요청을 하지 않았는데 `Checking your invitation code…`가 표시되며 버튼이 비활성화된다. 지연된 생성 요청이 완료된 뒤 입장 버튼이 다시 활성화된다. 떠난 생성 요청으로 만든 방은 기록에 나타난다. Android에서는 입장 화면을 캡처하기 전에 8초 지연이 끝났고, 생성된 방이 기록에 나타나는 동작을 확인했다.
- **근거** [생성 중](qa/artifacts/screenshots/web-320-26-create-loading.png) · [다른 화면의 잘못된 로딩](qa/artifacts/screenshots/web-320-26-new-screen-busy.png) · [응답 후 생성된 방](qa/artifacts/screenshots/web-320-26-leave-while-creating.png). 실행 로그 320px 및 390px `26`.
- **관련 코드와 원인** [king_controller.dart:241](flutter_app/lib/src/controller/king_controller.dart#L241)은 생성·입장을 하나의 `isRoomBusy`로 관리한다. [join_room_screen.dart:88](flutter_app/lib/src/screens/join_room_screen.dart#L88)은 앞선 생성 작업의 로딩도 코드 확인 중으로 표시한다. [create_room_screen.dart:240](flutter_app/lib/src/screens/create_room_screen.dart#L240)은 생성 완료 뒤 화면 이동 여부만 검사한다.
- **권장 수정** 진행 상태를 작업별로 추적하고, 생성 중 이탈 시 계속 처리되는지 안내한다. 다른 화면으로 들어간 뒤 늦게 수신한 응답이 현재 방 상태를 덮어쓰지 않도록 적용 범위를 제한한다.

### KING-005 · 게스트 로그아웃 한 번으로 기존 기록 접근을 잃음

- **심각도** High
- **발생 화면** 설정 → `Sign Out` → 게스트 재입장 → `Court Records`
- **재현 절차** 게스트로 방을 만들고 기록 목록에 표시되는지 확인한다. 설정에서 `Sign Out`을 한 번 누른다. 같은 기기에서 다시 게스트로 입장하고 기록 목록을 연다.
- **예상 동작** 게스트 로그아웃 전에 현재 신원과 기록 접근을 잃는다는 사실을 알려야 한다. 사용자는 이 단계에서 취소할 수 있어야 한다.
- **실제 동작** 확인 화면 없이 즉시 세션이 끝난다. 기존 신원을 잃는다는 경고는 이미 로그아웃한 뒤의 입장 화면에서 볼 수 있다. 새 게스트의 기록 목록에는 기존 방이 나타나지 않는다. 320px과 390px 웹에서 재현했다.
- **근거** [로그아웃 전 기록](qa/artifacts/screenshots/web-390-records-before-sign-out.png) · [한 번 누른 직후](qa/artifacts/screenshots/web-390-after-sign-out-click.png) · [새 게스트의 빈 기록](qa/artifacts/screenshots/web-390-records-after-new-guest.png) · [설정 테스트 로그](qa/artifacts/web-390-settings.json).
- **관련 코드와 원인** [settings_screen.dart:92](flutter_app/lib/src/screens/settings_screen.dart#L92)는 확인 없이 로그아웃을 호출한다. [supabase_auth_service.dart:12](flutter_app/lib/src/services/supabase_auth_service.dart#L12)의 재입장은 새 익명 세션을 만든다. [king_api_service.dart:92](flutter_app/lib/src/services/king_api_service.dart#L92)의 목록 조회는 현재 게스트 ID에 속한 기록만 읽는다.
- **권장 수정** 로그아웃 버튼을 누르면 이 게스트의 현재 기록 접근을 잃는다는 설명과 함께 취소·로그아웃을 선택할 수 있게 한다.

## 추가 검증이 필요한 소스 분석 결과

| ID | 잠정 심각도 | 화면과 발생 조건 | 예상 동작과 근거 | 권장 수정 및 미검증 항목 |
| --- | --- | --- | --- | --- |
| KING-S01 | Medium | 영어 UI. 두 사용자가 영어로 의견을 제출하고 실 AI 판결을 생성한다. | 영어 UI에서 판결도 영어로 읽을 수 있어야 한다. 프로덕션 프롬프트는 한국어 설명을 고정하며 UI 로캘이 요청에 포함되지 않는다. [index.tsx:343](supabase/functions/server/index.tsx#L343) · [king_api_service.dart:158](flutter_app/lib/src/services/king_api_service.dart#L158) | 방의 출력 언어를 명시하고 서버 프롬프트에 전달한다. 실제 OpenRouter 응답, 저장된 기존 판결 동작 및 스크린샷은 미검증이다. |
| KING-S02 | Medium | 판결 대기. 마지막 의견 제출 직후 여러 기기가 판결을 동시에 요청한다. | 방당 외부 판결 생성은 한 번으로 제한되어야 한다. 서버는 기존 판결 확인 이후 모델 호출을 수행하고, 뒤늦게 insert 충돌만 처리한다. [index.tsx:554](supabase/functions/server/index.tsx#L554) · [index.tsx:584](supabase/functions/server/index.tsx#L584) | 모델 호출 이전에 DB에서 방별 생성 권한을 원자적으로 확보한다. 실제 Edge Function의 동시 모델 호출 수·과금은 미검증이다. |
| KING-S03 | Medium | 방 요청에 서버나 연결이 장시간 응답하지 않는다. | 제한 시간 경과 후 재시도할 수 있어야 한다. Flutter 방 요청은 전송 및 본문 수신에 앱 수준의 제한 시간을 지정하지 않으며 공유 요청 상태가 완료될 때까지 다른 방 작업도 막을 수 있다. [king_api_service.dart:187](flutter_app/lib/src/services/king_api_service.dart#L187) · [king_controller.dart:241](flutter_app/lib/src/controller/king_controller.dart#L241) | 제한 시간, 작업별 로딩 상태, 모호한 성공/실패에 대한 멱등 처리 기준을 정의한다. 영구 무응답 조건은 미검증이다. |

## 실제 테스트 커버리지

| 시험 | 관찰 결과 |
| --- | --- |
| 인증, 홈, 설정, 빈 기록 목록 | 독립 게스트 두 세션 로그인 및 접근 확인. 영어·한국어 전환 확인. 게스트 로그아웃 직후 확인 화면의 부재와 새 세션의 빈 기록 확인. |
| 방 생성 및 경계 입력 | 빈/공백 필드, 120자 주제 제한, 기호 입력, 최소 2인 설정, 왕 선택과 팝업, 초대 코드 표시·복사. |
| 초대 코드 | `12!?`에서 제출 비활성화. 존재하지 않는 `zzzz`의 요청과 오류 문구. 소문자 발급 코드를 대문자로 입력해 같은 방에 입장. 실제 난수 생성과 레거시 코드의 운영 DB 데이터는 범위 밖. |
| 동시 참여와 의견 | 서로 다른 두 게스트로 같은 방을 열었다. 300자 제한 확인. 빠른 두 번 클릭에 의견 POST 1회. 다른 기기의 제출 수가 이전 값에 머무는 현상 재현. |
| AI 대기와 실패/재시도 | 설정 인원이 제출하기 전 대기. 두 번째 제출 후 로딩과 버튼 비활성화. 합성 503과 `VERDICT_FAILED` 메시지, 재시도 후 결과 이동. 실제 AI 생성은 미검증. |
| 권한, 저장 및 동기화 | 일반 참여자는 종료 버튼에 접근할 수 없고 확정 버튼은 비활성화. 방장 확정 후 참여자 화면이 다음 폴링에서 `View Final Record`로 바뀐다. 두 사용자가 기록에서 결과를 다시 열었다. |
| 네트워크, 나가기, 재입장, 종료 | Chromium 오프라인 및 Android 비행기 모드에서 입장 오류 확인. 연결 복구 후 동일 코드 재시도. 뒤로 가기 후 재입장, 종료 다이얼로그 취소·확정 및 참여자의 종료 상태 갱신 조건 확인. 지연된 생성 중 이탈 후 다른 화면의 잘못된 로딩 확인. |
| 화면 크기와 영어 문구 | 320px 및 390px Flutter 웹에서 화면과 조작 가능한 컨트롤을 캡처했다. Android 키보드가 표시된 의견 입력 화면을 캡처했고, 백그라운드 전환 및 복귀 후 초안이 유지됐다. 관찰한 핵심 경로에서 화면 오버플로로 인한 기능 차단은 없었다. `Court` / `Council` 혼용은 낮은 우선순위의 문구 정리 항목이다. |

언어 설정의 프로세스 재시작 후 유지, iOS, 회전, 화면 낭독기, 실제 서비스의 방 정원 초과와 권한 검증, 운영 환경 네트워크는 미검증이다. 자동 조작 실패는 테스트 로그의 `needs-review`로 표시했다. 합성 HTTP 404/409/503은 각 예외 처리 시나리오의 증거에 포함했다.

## 스크립트와 증거

- [실행 및 API 키 설정](qa/README.md)
- [Midscene Android 실행기](qa/midscene-android.mjs) · [공통 탐색 절차](qa/explore.mjs) · [Playwright 실행기](qa/browser.mjs)
- [Android UI와 요청 로그](qa/artifacts/android-adb-steps.json) · [방장 logcat](qa/artifacts/android-logcat-0.log) · [참여자 logcat](qa/artifacts/android-logcat-1.log)
- [390px UI와 요청 로그](qa/artifacts/web-390-steps.json) · [320px UI와 요청 로그](qa/artifacts/web-320-steps.json) · [스크린샷 디렉터리](qa/artifacts/screenshots)
