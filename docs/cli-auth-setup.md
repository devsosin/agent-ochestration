# Gemini CLI · Codex CLI (헬퍼)

프로젝트 컨테이너에서 headless로 부르는 보조 CLI. 용도: 웹·마케팅 자료조사, 폴더 구조 조사 보고, 이미지 생성(Gemini NanoBanana, Codex GPT 이미지), Claude 작업 중 파일 탐색·범위가 좁은 구현 위임. 사용 규칙은 [hub/CLAUDE.md](../hub/CLAUDE.md) "Gemini and Codex helpers".

## 구성

| 항목 | 내용 |
|---|---|
| 설치 | 모든 이미지(`base` 상속): `@google/gemini-cli`, `@openai/codex`, NanoBanana MCP(`/opt/nanobanana`, 커밋 고정). `proj build`, 버전은 build arg `GEMINI_CLI_VERSION`·`CODEX_VERSION`·`NANOBANANA_REF` |
| 인증 | Gemini·Codex는 구독 OAuth(Google 로그인 / ChatGPT 로그인). NanoBanana만 Gemini API 키 (Google 로그인을 쓰지 못함) |
| 보관 | 호스트 `~/.agent-hub/accounts/<alias>/gemini/`, `codex/` (700), `nanobanana.key` (600). 이미지·git에는 없음 |
| 마운트 | `${ACCOUNT_DIR}/gemini` → `~/.gemini`, `${ACCOUNT_DIR}/codex` → `~/.codex` (쓰기 가능 — 두 CLI가 토큰을 그 자리에서 갱신). `nanobanana.key` → secret `/run/secrets/nanobanana_key` (`ask-gemini`만 읽어 NanoBanana에 넘김) |
| `.env` 변수 | 추가 없음. 프로젝트 env 파일의 기존 `ACCOUNT_DIR`로 경로가 정해짐 |
| 호스트 imagegen | 별개. 호스트 `~/.codex` 로그인은 imagegen MCP 전용으로 그대로 |

## 권한과 훅

두 CLI의 모든 도구 호출은 Claude 에이전트와 같은 guard 훅을 거친다: `image/hooks/cli-guard`가 호출을 Claude 도구 이름으로 바꿔 `guard`에 넘김.

| CLI | 훅 위치 | 덮어쓰기 |
|---|---|---|
| Gemini | `/etc/gemini-cli/settings.json` `hooks.BeforeTool` (시스템 설정 = 최우선) | 사용자·프로젝트 설정보다 우선. 설정 파일 쓰기는 guard가 막음 |
| Codex | `/etc/codex/requirements.toml` managed `PreToolUse`, `allow_managed_hooks_only`, `onFailure = "block"` | 사용자·프로젝트 훅 무시, 신뢰 확인 불필요 |

막는 것: guard 규칙 전부(`.env`, 프로젝트 밖 쓰기, 병합·기본 브랜치 push, commit 비밀값, 토큰 build arg) + `/run/secrets`·`*.pem`·`*.key`·두 CLI 로그인 파일 읽기, 두 CLI 설정·훅 파일 수정. 래퍼가 `GH_TOKEN`·Claude·knowledge 토큰과 `AGENT_HUB_ALLOW_MERGE`를 빼므로 헬퍼는 push·병합을 못 한다(commit은 호출한 Claude가).

## 로그인 (맥미니 터미널, 사용자만)

먼저 `proj build`, 처음 한 번 `proj up <name>`(마운트·secret이 들어간 컨테이너). 로그인은 그 계정 폴더만 마운트한 임시 컨테이너에서 한다.

```bash
proj account login sosin codex        # URL 열고 ChatGPT 로그인 → 코드 입력 (device code)
proj account login sosin gemini       # "Login with Google" → URL 열고 로그인 → 코드 붙여 넣기 → /quit
proj account login sosin nanobanana   # AI Studio API 키 입력 (호스트에서 짧은 요청으로 확인 후 저장, 빈 값은 삭제)
proj account login sosin status       # gemini=yes codex=yes nanobanana=yes  (proj account ls에도 표시)
```

- Codex device code 로그인이 막혀 있으면 ChatGPT 설정 → 보안에서 켠다.
- NanoBanana 키: aistudio.google.com/apikey. 이미지 모델은 보통 결제 연결이 필요하다.
- 실행 중인 컨테이너도 다음 호출부터 새 로그인·키를 쓴다(재생성 불필요). 같은 계정의 프로젝트들이 함께 쓴다.

## 래퍼 (컨테이너 안, `--help`)

| 명령 | 동작 | 기본 시간 |
|---|---|---|
| `ask-gemini <prompt\|->` | 읽기 전용(plan): 읽기·grep·Google 검색·`web_fetch`. `/refs/*` 포함. 답만 출력 | 300초 |
| `ask-gemini --write <prompt>` | 모든 도구(yolo): 조사 결과 파일 저장, 수정, 명령, NanoBanana. commit 안 함 | 1200초 |
| `ask-gemini --image <out.png> [--ref <img>]… <설명>` | NanoBanana 도구만, 임시 폴더에서 생성 → `<out>`에 저장(덮어쓰지 않음) | 300초 |
| `ask-codex <prompt\|->` | `-s read-only`, 마지막 메시지만 출력. Codex 샌드박스가 안 되면 거부(exit 4) | 600초 |
| `ask-codex --write <prompt>` | `-s danger-full-access`(컨테이너가 샌드박스, 훅이 통제). commit 안 함 | 1200초 |
| `ask-codex --image <out.png> [--ref <img>]… <설명>` | GPT 이미지 생성만(셸·파일 읽기 끔) → `<out>` | 300초 |

공통: 답 12 KB에서 자름(`--max-bytes`, `ASK_MAX_BYTES`), `--timeout`, `--model`. 종료 코드: 2 사용법, 3 로그인·키 없음, 4 샌드박스 없음, 124 시간 초과.

결과 받기: 읽기 전용 답은 stdout(`proj ask`가 허브에 출력하고 `answer.md`로 보관). 파일로 남길 조사 결과는 작업 안에서 `--write`로 저장, 이미지는 `--image` 경로.

허브는 `proj ask <name> gemini|codex [--image <file>] …`로 부른다(읽기 전용·이미지만, `--write` 없음). 기록: `~/.agent-hub/tasks/<name>/asks/<id>/`(`prompt.txt`, `answer.md`, 이미지), 한 줄 로그 `~/.agent-hub/ask.log`.

## 사용량

`proj usage --refresh`가 계정마다 `agent-usage`를 임시 컨테이너에서 실행(모델 호출 없음), `proj usage`가 Claude 줄 아래에 보여 줌.

| CLI | 읽는 곳 | 표시 |
|---|---|---|
| Codex | `codex app-server`의 `account/rateLimits/read` (ChatGPT 플랜) | `codex (plus)  5h 12% (until …)  7d 40%` |
| Gemini | `gemini --list-models`로 로그인 갱신 후 Code Assist `loadCodeAssist`·`retrieveUserQuota` (Gemini CLI가 쓰는 API) | 모델별 사용률, 많이 쓴 3개 |

NanoBanana(API 키)는 한도 API가 없어 표시하지 않음(AI Studio에서 확인). Gemini의 quota API는 공개 문서가 없는 내부 API라 바뀌면 `error:`로 보인다.

## 스모크 테스트

```bash
proj ask <name> gemini "Reply with exactly: ok"
```

```bash
proj ask <name> codex "Reply with exactly: ok"
```

```bash
proj ask <name> gemini --image smoke.png "a small blue square"
```

컨테이너 안(`proj shell <name>`): `ask-gemini "Reply with exactly: ok"`, `ask-codex "Reply with exactly: ok"`.

## 한계

- 훅은 guard와 같은 문자열 검사라 마음먹은 셸은 우회할 수 있다. GitHub 브랜치 보호가 최종 차단.
- 실제 로그인·호출, 두 CLI에서 훅이 실제로 호출을 막는지, Codex Linux 샌드박스가 OrbStack에서 되는지는 맥미니에서 미확인 (가짜 CLI 테스트: `tests/ask.test.sh`, 훅 매핑: `tests/hooks.test.sh`). 샌드박스가 안 되면 `ask-codex` 읽기 전용은 exit 4 → 탐색은 `ask-gemini`로.
