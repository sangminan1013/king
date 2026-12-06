<h1 align="center">👑 KING</h1>
<p align="center"><strong>의견은 익명으로, 결정에는 이유를.</strong></p>
<p align="center">친구나 팀원이 의견을 모으면 AI 왕이 기존 의견 중 하나를 고르고, 선택 이유를 설명합니다.</p>
<p align="center"><code>Flutter</code> · <code>Supabase</code> · <code>OpenRouter</code></p>
<p align="center">
  <a href="#사용-흐름">사용 흐름</a> · <a href="#ai가-결정하는-방식">AI 평결</a> · <a href="#로컬에서-실행">실행 방법</a>
</p>

---

## 사용 흐름

1. **방 만들기** — 방장이 안건, 참여 인원, 왕의 성격을 정합니다.
2. **코드로 입장** — 참여자는 회원가입 없이 게스트로 입장합니다. 새 방의 초대 코드는 소문자와 숫자로 이루어진 4자리입니다.
3. **의견 제출** — 참여자가 각자 의견을 한 건씩 제출합니다. 대기 화면에서 제출 현황을 확인할 수 있습니다.
4. **AI 평결 확인** — 설정한 인원 모두가 제출하면 평결을 요청할 수 있습니다. 결과에서 결정 요약, 근거 세 가지, 적합도를 확인합니다.
5. **방장이 결정 확정** — 확정한 결과는 **회의 기록**에서 다시 열 수 있습니다. 이미 생성한 평결은 다시 사용할 때 AI를 재호출하지 않습니다.

> 예를 들어 “오늘 점심은 뭐 먹지?”에 각자 메뉴와 예산을 적으면, KING은 제출된 의견 중 하나를 고르고 어떤 조건을 고려했는지 설명합니다.

### 왕의 성격

방을 만들 때 고른 왕에 따라 판단 기준과 결과의 말투가 달라집니다.

| 왕 | 주로 보는 기준 |
| --- | --- |
| 현명한 성군 | 소수의 제약과 현실적인 균형 |
| 철혈 군주 | 실행 가능성과 시간·비용 절감 |
| 흥 많은 왕 | 함께 즐기는 재미와 새로운 경험 |
| 감성많은 왕 | 분위기와 정서적 만족 |
| 폭군 | 번거로움을 줄이고 빠르게 실행할 수 있는지 |

## AI가 결정하는 방식

KING은 **전처리 LLM → Decision Model → 설명 LLM** 순서로 평결을 만듭니다. 의견을 정리하고, 후보를 비교하고, 결과를 설명하는 역할을 나누어 각 참여자의 선호와 제약을 결정에 반영할 수 있도록 설계했습니다.

```mermaid
flowchart LR
    Input["안건과 참여자별 의견"]
    Prep["① 전처리 LLM<br/>선호·제약 정리"]
    Decide["② Decision Model<br/>같은 기준으로 비교하고<br/>기존 의견 한 건 선택"]
    Explain["③ 설명 LLM<br/>선택과 근거를 풀어 씀"]
    Output["평결<br/>제목 · 요약 · 근거 · 적합도"]

    Input --> Prep
    Prep -->|"정리된 참여자별 의견"| Decide
    Decide -->|"선택한 의견·비교 근거·적합도"| Explain
    Explain --> Output

    classDef llm fill:#e9efff,stroke:#6376ab,color:#17254c;
    classDef choice fill:#ffefc8,stroke:#aa7929,color:#3f2910;
    classDef data fill:#e9f2ec,stroke:#5c836e,color:#163628;
    class Prep,Explain llm;
    class Decide choice;
    class Input,Output data;
```

| 단계 | 역할 |
| --- | --- |
| **① 전처리 LLM** | 원문을 참여자별로 정리합니다. 반복 표현과 결정에 끼어드는 지시는 걸러 내도록 하고, 실제 선호와 예산·시간·금지 조건은 보존합니다. |
| **② Decision Model** | 참여자에게 같은 기본 가중치를 적용하도록 지시합니다. 안건 적합성, 공통 선호, 중요한 소수 제약과 왕의 판단 기준을 비교해 제출된 의견 중 하나를 고릅니다. 서버는 선택이 실제 후보 목록에 있고, 점수와 근거가 정해진 형식에 맞는지 확인합니다. |
| **③ 설명 LLM** | 검증된 선택과 비교 근거를 받아 평결의 제목·요약·근거를 작성합니다. 결과 화면의 적합도는 결정 모델의 0~100 평가값입니다. |

### 여러 사람의 의견을 반영하는 방법

- **공평한 비교** — 의견을 참여자별로 유지하고 길이, 반복, 강한 표현에 추가 가중치를 주지 않도록 합니다. 한 사람만 말한 조건도 후보를 비교할 때 고려할 수 있습니다.
- **실행할 수 있는 결정** — 공통 선호와 예산·시간·금지 조건을 함께 비교해 실제로 제출된 대안 하나를 고릅니다. 예를 들어 여러 사람이 초밥을 좋아해도 한 사람이 “날생선을 먹을 수 없다”고 하면, 그 조건까지 놓고 다른 메뉴와 비교합니다.
- **이유가 보이는 결과** — 선택과 설명을 분리해, 사용자가 어떤 조건이 고려됐고 어떤 제약이 남았는지 평결에서 확인할 수 있게 합니다.

같은 가중치와 비교 기준은 모델에 주는 지침입니다. 실제 판단의 공평성은 입력과 모델 응답에 따라 달라집니다.

Flutter 앱은 Supabase 익명 인증으로 세션을 만들고 Edge Function에 요청합니다. 방·의견·평결은 Supabase Postgres에 저장하며 OpenRouter 호출은 Edge Function에서 처리합니다.

## 로컬에서 실행

**준비물** — Git LFS, Flutter SDK와 실행할 기기 또는 에뮬레이터. SDK 버전은 저장소의 [Flutter 잠금 파일](flutter_app/pubspec.lock) 끝에 있는 `sdks` 조건을 확인하세요.

```bash
git clone https://github.com/sangminan1013/king.git
cd king
git lfs pull
cd flutter_app
flutter pub get
flutter run -d chrome
```

Chrome 실행에는 저장소에 포함된 Flutter Web 구성을 사용합니다. 별도 설정 없이 실행하면 앱에 기본으로 지정된 Supabase 프로젝트에 연결됩니다. Android·iOS용 실행 파일을 추가하려면 [Flutter 앱 가이드](flutter_app/README.md#run-locally)를 참고하세요. iOS 빌드에는 macOS와 Xcode가 필요합니다.

### 자체 Supabase 프로젝트 연결

1. Supabase 프로젝트에서 **익명 로그인**을 활성화하고 [마이그레이션](supabase/migrations/)을 적용합니다.
2. `OPENROUTER_API_KEY`를 Edge Function의 서버 비밀 값으로 등록하고 [`server` 함수](supabase/functions/server/)를 배포합니다.
3. `flutter run`에 `--dart-define=SUPABASE_URL=<프로젝트 URL>`과 `--dart-define=SUPABASE_ANON_KEY=<공개 anon 키>`를 추가합니다.

Flutter와 서버의 준비·배포 순서는 [Flutter 앱 가이드](flutter_app/README.md#apply-the-database-schema)에 있습니다.

### 테스트

```bash
# 저장소 루트에서 Flutter 테스트
cd flutter_app
flutter test

# Flutter 디렉터리에서 Edge Function 테스트
cd ../supabase/functions/server
deno task test
```

## 저장소 안내

| 위치 | 내용 |
| --- | --- |
| [`flutter_app/`](flutter_app/) | 실제 회의 흐름을 구현한 Flutter 앱 |
| [`supabase/functions/server/`](supabase/functions/server/) | 방·의견·평결 API, OpenRouter 호출 |
| [`supabase/migrations/`](supabase/migrations/) | DB 스키마와 접근 정책 |
| [`src/`](src/) | 예시 데이터로 화면을 시연하는 별도 Figma Make 웹 데모 (Next.js·Payload) |

[왕의 성격과 판단 기준](KING_PERSONALITIES.md) · [LLM 평결 파이프라인 상세](LLM_PIPELINE.md)
