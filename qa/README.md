# KING UI QA

Windows PowerShell 기준이다. Flutter 3.47+, Android SDK와 Android Studio의 Java, Node.js 22+, npm이 필요하다. 의존성과 앱 빌드는 QA 폴더 또는 임시 디렉터리에 생성한다.

## 실행

저장소 루트의 첫 번째 터미널에서 QA 전용 서버를 시작한다. 서버 재시작 시 합성 계정·방·의견·판결이 초기화된다.

```powershell
cd qa
npm ci
npm run fixture
```

두 번째 터미널에서 Android APK를 빌드한다. 아래 AVD 이름은 자신의 테스트 AVD로 바꾼다. 같은 AVD를 읽기 전용으로 여러 번 실행하면 각 세션의 앱 저장소가 분리된다.

```powershell
$env:ANDROID_HOME = "$env:LOCALAPPDATA/Android/Sdk"
$env:JAVA_HOME = 'C:/Program Files/Android/Android Studio/jbr'
$env:MIDSCENE_ADB_PATH = "$env:ANDROID_HOME/platform-tools/adb.exe"
powershell -NoProfile -ExecutionPolicy Bypass -File .\qa\build.ps1 android
& "$env:ANDROID_HOME/emulator/emulator.exe" -list-avds
```

Android Studio Device Manager 또는 두 터미널에서 각각 다음처럼 에뮬레이터를 실행한다.

```powershell
& "$env:ANDROID_HOME/emulator/emulator.exe" -avd Pixel_8 -port 5554 -read-only -no-snapshot
& "$env:ANDROID_HOME/emulator/emulator.exe" -avd Pixel_8 -port 5556 -read-only -no-snapshot
```

아래 `$qaApk`에는 빌드 스크립트가 출력한 APK 경로를 지정한다. 매 실행에 새 QA 에뮬레이터 세션을 사용하면 이전 게스트 기록과 섞이지 않는다. Android 에뮬레이터에서 오프라인 시나리오는 비행기 모드를 잠시 켰다가 복원한다.

```powershell
& $env:MIDSCENE_ADB_PATH devices -l
& $env:MIDSCENE_ADB_PATH -s emulator-5554 install -r $qaApk
& $env:MIDSCENE_ADB_PATH -s emulator-5556 install -r $qaApk
cd qa
$env:KING_EXPECT_FIXED = '1'
npm run android -- emulator-5554 emulator-5556
```

모델 키 없이도 Midscene Android 장치 연결과 스크린샷이 작동한다. 이 모드는 접근성 노드와 ADB를 통해 버튼을 누른다. 조작이 실패한 경우 로그를 `needs-review`로 표시하고 다음 단계를 계속 실행한다. 실행 종료 코드는 조작 또는 캡처 실패 여부를 나타낸다. 개별 시나리오의 예상 동작과 비교하려면 JSON의 UI 상태와 스크린샷을 함께 본다.

### Midscene 비전 모델 켜기

다음 설정은 현재 PowerShell 세션에만 적용한다. 실제 키는 입력 프롬프트에서 넣는다. 사용할 수 있는 모델은 공급자 계정에서 확인한다. 이 모드에서는 합성 테스트 앱 화면을 지정한 모델 공급자에 전송한다. [공식 모델 설정](https://www.midscenejs.com/model-api-setup) · [Android JavaScript SDK](https://www.midscenejs.com/sdk/android).

```powershell
$env:KING_MIDSCENE_AI = '1'
$env:MIDSCENE_MODEL_BASE_URL = 'https://api.openai.com/v1'
$env:MIDSCENE_MODEL_NAME = 'gpt-6-sol'
$env:MIDSCENE_MODEL_FAMILY = 'gpt-6'
$env:MIDSCENE_MODEL_API_KEY = [System.Net.NetworkCredential]::new('', (Read-Host 'Midscene model API key' -AsSecureString)).Password
npm run android -- emulator-5554 emulator-5556
Remove-Item Env:MIDSCENE_MODEL_API_KEY,Env:KING_MIDSCENE_AI
```

Midscene 키는 QA 모델용이다. 앱의 실제 판결을 검증할 때는 별도 Supabase 테스트 프로젝트에 스키마와 Edge Function을 마련하고, 해당 프로젝트 서버 비밀 변수에 `OPENROUTER_API_KEY`를 등록한다. Flutter에는 테스트 프로젝트 URL과 공개 클라이언트 키만 넘긴다. 이 저장소의 QA 실행기는 안전하게 합성 서버로 연결되도록 고정되어 있다.

### Flutter 웹의 두 사용자 실행

저장소 루트에서 웹 빌드를 생성하고, 서버가 실행 중일 때 브라우저 테스트를 시작한다. Chrome 또는 Edge를 자동으로 찾는다. 다른 Chromium 실행 파일은 `KING_CHROME`으로 지정할 수 있다.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\qa\build.ps1 web
cd qa
$env:KING_EXPECT_FIXED = '1'
npm run browser
$env:KING_WIDTH = '320'
npm run browser
npm run browser -- --settings
npm run browser -- --timeout
```

## 30명 동시 참여 검증

로컬 QA 서버와 Flutter 웹 빌드가 준비된 상태에서 실행한다. 브라우저 테스트는 게스트마다 독립 Chromium 컨텍스트를 사용한다. SQL 테스트는 PGlite에서 저장소의 실제 마이그레이션을 처음부터 적용한 뒤 2명, 12명, 30명 정원과 초과 입장, 중복 제출, 판결 생성 권한 및 만료를 검증한다. Edge Function 테스트는 로컬 대체 Auth·모델 응답으로 동시 판결 요청과 결과 재사용을 검사한다.

```powershell
cd qa
$env:KING_LOAD_USERS = '30'
npm run browser -- --load
npm run room-load
$qaDeno = (Resolve-Path .\node_modules\.bin\deno.cmd).Path
Push-Location ..\supabase\functions\server
& $qaDeno task test
Pop-Location
```

실물 기기는 별도 Supabase 테스트 프로젝트에 마이그레이션을 적용하고 Edge Function을 배포한 다음 테스트 프로젝트 URL과 공개 키로 빌드한다. 방장 포함 30대에서 같은 초대 코드로 입장하고 동시에 의견을 제출한다. 31번째 입장, 모든 참가자의 동일한 판결 조회, 방장 확정 후 기록 재조회까지 확인한다. 새 익명 세션을 같은 Wi-Fi에서 반복 생성하면 기본 IP당 시간당 30회 가입 제한에 도달할 수 있다. 미리 만든 테스트 게스트 세션으로 진행하거나 테스트 프로젝트의 제한을 확인한다. 비대칭 서명 키를 사용하는 프로젝트에서는 Edge Function이 공개 JWKS로 JWT를 검증한다. [Supabase Auth 제한](https://supabase.com/docs/guides/auth/rate-limits) · [Supabase JWT 검증](https://supabase.com/docs/reference/javascript/auth-getclaims).

### 여러 방에서 동시에 LLM 요청

위의 `deno task test`는 30개 방을 만들고 방마다 두 명의 게스트로 제출한 뒤 판결을 동시에 요청한다. OpenRouter의 429와 대기 시간을 합성 응답으로 재현한다. `npm run room-load`는 실제 마이그레이션 SQL에서 서로 다른 방의 공통 상한 및 대기 후 재개를 확인한다.

테스트 프로젝트에 동시 판결 제한 마이그레이션과 Edge Function을 적용하면 `KING_MAX_ACTIVE_VERDICTS`로 동시 처리할 방 수를 정할 수 있다. 기본값은 2다. 실제 공급자 용량을 확인할 때는 여러 방에서 제출을 완료하고 판결 요청을 동시에 보낸 뒤 성공·혼잡 응답, `Retry-After`, 완료까지의 시간, 모델 사용량을 점검한다. [OpenRouter 오류·재시도 가이드](https://learn.openrouter.ai/courses/first-request/when-a-request-fails).

Flutter 웹에서 혼잡 시 앱 안내와 자동 확인을 재현하려면 `KING_EXPECT_FIXED=1` 및 `KING_VERIFY_CAPACITY=1`을 설정하고 `npm run browser`를 실행한다. 테스트가 한 번의 혼잡 응답과 3초 대기 시간을 넣고, 별도 클릭 없이 판결 화면이 열리는지 확인한다.

## 실행 증거

- `artifacts/screenshots/`에 단계별 실제 앱 화면을 저장한다.
- `artifacts/*-steps.json`에 조작 결과와 합성 서버 요청을 저장한다.
- `artifacts/android-logcat-*.log`에 Android Flutter 실행 로그를 저장한다.
- 비전 모델 실행 시 `midscene_run/report/`에 Midscene 리포트가 생성된다.

동일한 종류와 화면 폭으로 다시 실행하면 대응하는 증거 파일을 덮어쓴다. 합성 서버에서 지연이나 오류를 한 번만 적용하므로 브라우저 탐색과 Android 탐색은 차례로 실행하는 편이 안정적이다.
