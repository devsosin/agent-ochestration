# Gemini CLI · Codex CLI (헬퍼)

프로젝트 컨테이너에서 headless로 부르는 보조 CLI. 용도: 웹·마케팅 자료조사, 폴더 구조 조사 보고, 이미지 생성(Gemini NanoBanana, Codex GPT 이미지), Claude 작업 중 파일 탐색·범위가 좁은 구현 위임. 사용 규칙은 [hub/CLAUDE.md](../hub/CLAUDE.md) "Gemini and Codex helpers".

## 구성

| 항목 | 내용 |
|---|---|
| 설치 | 모든 이미지(`base` 상속): `@google/gemini-cli`, `@openai/codex`, NanoBanana MCP(`/opt/nanobanana`, 커밋 고정). `proj build`, 버전은 build arg `GEMINI_CLI_VERSION`·`CODEX_VERSION`·`NANOBANANA_REF` |
| 인증 | Gemini·Codex는 구독 OAuth(Google 로그인 / ChatGPT 로그인). NanoBanana만 Gemini API 키 (Google 로그인을 쓰지 못함) |
| 헬퍼 계정 | Claude 계정과 따로 나열하는 Codex(ChatGPT)·Gemini(Google) 로그인. 호스트 `~/.agent-hub/helpers/codex/<이름>/`, `helpers/gemini/<이름>/` (700). `proj helper ls` |
| 연결 | Claude 계정마다 도구당 하나: `accounts/<alias>/helpers`(`codex=<이름>`, `gemini=<이름>`, `proj helper use`). 여러 Claude 계정이 한 헬퍼 계정을 함께 써도 됨 |
| 마운트 | 그 프로젝트 Claude 계정의 헬퍼 계정 폴더 → `~/.codex`, `~/.gemini` (쓰기 가능 — 두 CLI가 토큰을 그 자리에서 갱신하므로 공유는 같은 폴더 마운트로만, 복사하면 갱신 때 서로 로그아웃됨). 연결이 없으면 프로젝트 전용 빈 폴더 `helpers/none/<name>/`. `bin/proj`가 `CODEX_DIR`·`GEMINI_DIR`을 정함 |
| NanoBanana | Claude 계정의 `accounts/<alias>/nanobanana.key` (600) → secret `/run/secrets/nanobanana_key` (`ask-gemini`만 읽어 NanoBanana에 넘김) |
| 옛 위치 | `accounts/<alias>/codex`·`gemini`에 있던 로그인은 `proj`가 처음 실행될 때 `helpers/<tool>/<alias>`로 옮기고 연결함. 실행 중 프로젝트는 `proj up <name>` |
| 호스트 imagegen | 별개. 호스트 `~/.codex` 로그인은 imagegen MCP 전용으로 그대로 |

## 권한과 훅

두 CLI의 모든 도구 호출은 Claude 에이전트와 같은 guard 훅을 거친다: `image/hooks/cli-guard`가 호출을 Claude 도구 이름으로 바꿔 `guard`에 넘김.

| CLI | 훅 위치 | 덮어쓰기 |
|---|---|---|
| Gemini | `/etc/gemini-cli/settings.json` `hooks.BeforeTool` (시스템 설정 = 최우선) | 사용자·프로젝트 설정보다 우선. 설정 파일 쓰기는 guard가 막음 |
| Codex | `/etc/codex/requirements.toml` managed `PreToolUse`, `allow_managed_hooks_only`, `onFailure = "block"` | 사용자·프로젝트 훅 무시, 신뢰 확인 불필요 |

막는 것: guard 규칙 전부(`.env`, 프로젝트 밖 쓰기, 병합·기본 브랜치 push, commit 비밀값, 토큰 build arg) + `/run/secrets`·`*.pem`·`*.key`·두 CLI 로그인 파일 읽기, 두 CLI 설정·훅 파일 수정. 래퍼가 `GH_TOKEN`·Claude·knowledge 토큰과 `AGENT_HUB_ALLOW_MERGE`를 빼므로 헬퍼는 push·병합을 못 한다(commit은 호출한 Claude가).

## 로그인 (맥미니 터미널, 사용자만)

먼저 `proj build`, 처음 한 번 `proj up <name>`(마운트·secret이 들어간 컨테이너). 로그인은 그 헬퍼 계정 폴더만 마운트한 임시 컨테이너에서 한다.

```bash
proj helper login codex main          # URL 열고 ChatGPT 로그인 → 코드 입력 (device code)
proj helper login gemini main         # "Login with Google" → URL 열고 로그인 → 코드 붙여 넣기 → /quit
proj helper use sosin codex main      # sosin 계정의 프로젝트가 Codex 계정 main을 씀
proj helper use fins codex main       # fins도 같은 Codex 계정을 함께 씀
proj helper ls                        # codex / gemini 계정, 로그인, 쓰는 Claude 계정, 한도
proj account login sosin nanobanana   # AI Studio API 키 입력 (호스트에서 짧은 요청으로 확인 후 저장, 빈 값은 삭제)
```

- 떼기: `proj helper use <alias> codex -`(그 Claude 계정만), `proj helper logout codex <이름>`(로그인 삭제, 연결 유지), `proj helper rm codex <이름>`(쓰는 계정이 없을 때 삭제).
- 줄임: `proj account login <alias> codex|gemini` = 그 계정이 쓰는 헬퍼 계정(없으면 `<alias>`)에 로그인 + 연결.

- Codex device code 로그인이 막혀 있으면 ChatGPT 설정 → 보안에서 켠다.
- Gemini가 로그인 뒤 "Enter Gemini API Key"를 띄우면: 이미지의 시스템 설정(`/etc/gemini-cli/settings.json`)이 무시된 것. Gemini는 root 소유가 아니거나 group·other 쓰기가 가능한 시스템 설정을 경고 없이 건너뛰고(그룹 쓰기 가능한 checkout으로 빌드한 이미지), 그러면 로그인 방식·guard 훅·NanoBanana가 모두 빠진다. Esc로 나가 `proj build` 후 다시 로그인. 지금은 이미지가 모드를 고정하고, `proj helper login gemini`가 먼저 확인하며, 헬퍼 계정 폴더의 `settings.json`에도 Google 로그인을 적는다. 시스템 설정은 `enforcedType`으로 Google 로그인만 허용
- NanoBanana 키: aistudio.google.com/apikey. 이미지 모델은 보통 결제 연결이 필요하다.
- 같은 헬퍼 계정에 다시 로그인하면 실행 중인 컨테이너도 다음 호출부터 쓴다(재생성 불필요). 연결을 바꾸면(`helper use`) 마운트가 바뀌므로 컨테이너를 다시 만든다.
- 공유한 헬퍼 계정은 한도도 함께 쓴다. 여러 컨테이너가 동시에 토큰을 갱신하면 드물게 다시 로그인해야 할 수 있다.
- ChatGPT·Google 구독은 한 사람 것. 다른 사람의 Claude 계정과 공유하지 않는다.

## 래퍼 (컨테이너 안, `--help`)

| 명령 | 동작 | 기본 시간 |
|---|---|---|
| `ask-gemini <prompt\|->` | 읽기 전용(plan): 읽기·grep·Google 검색·`web_fetch`. `/refs/*` 포함. 답만 출력 | 300초 |
| `ask-gemini --write <prompt>` | 모든 도구(yolo): 조사 결과 파일 저장, 수정, 명령, NanoBanana. commit 안 함 | 1200초 |
| `ask-gemini --image <out.png> [--ref <img>]… <설명>` | NanoBanana 도구만, 임시 폴더에서 생성 → `<out>`에 저장(덮어쓰지 않음) | 300초 |
| `ask-codex <prompt\|->` | `-s read-only`, 마지막 메시지만 출력. Codex 샌드박스가 안 되면 거부(exit 4) | 600초 |
| `ask-codex --write <prompt>` | `-s danger-full-access`(컨테이너가 샌드박스, 훅이 통제). commit 안 함 | 1200초 |
| `ask-codex --image <out.png> [--ref <img>]… <설명>` | GPT 이미지 생성만(셸·파일 읽기 끔) → `<out>` | 300초 |
| `ask-codex --task [--last <file>] [--resume <thread>]` | `proj task --codex` 전용: Codex가 작업 에이전트. 전체 권한, 지시 그대로, JSON 이벤트를 stdout으로, 마지막 답은 `--last`. 스레드를 남겨 `--resume`으로 이어감 ([proj.md](proj.md) "Codex 작업") | 3600초 |

공통: 답 12 KB에서 자름(`--max-bytes`, `ASK_MAX_BYTES`), `--timeout`, `--model`. 종료 코드: 2 사용법, 3 로그인·키 없음, 4 샌드박스 없음, 5 Gemini 시스템 설정이 무시될 상태(guard 훅 없이 돌지 않도록 거부 → `proj build`), 124 시간 초과.

결과 받기: 읽기 전용 답은 stdout(`proj ask`가 허브에 출력하고 `answer.md`로 보관). 파일로 남길 조사 결과는 작업 안에서 `--write`로 저장, 이미지는 `--image` 경로.

허브는 `proj ask <name> gemini|codex [--image <file>] …`로 부른다(읽기 전용·이미지만, `--write` 없음). 기록: `~/.agent-hub/tasks/<name>/asks/<id>/`(`prompt.txt`, `answer.md`, 이미지), 한 줄 로그 `~/.agent-hub/ask.log`.

## 사용량

`proj usage --refresh`가 로그인된 헬퍼 계정마다 `agent-usage`를 그 폴더만 마운트한 임시 컨테이너에서 실행(모델 호출 없음, Claude 확인과 함께 모두 동시에), `proj usage`·`proj helper ls`가 헬퍼 계정별로 보여 줌. 결과 `~/.agent-hub/usage/helpers/<tool>.<이름>.jsonl`.

| CLI | 읽는 곳 | 표시 |
|---|---|---|
| Codex | `codex app-server`의 `account/rateLimits/read` (ChatGPT 플랜) | `codex (plus)  5h 12% (until …)  7d 40%` |
| Gemini | 접근 토큰이 5분 안에 만료될 때만 `gemini --list-models`로 갱신(느린 부분), 그다음 Code Assist `loadCodeAssist`·`retrieveUserQuota` (Gemini CLI가 쓰는 API) | 모델별 사용률, 많이 쓴 3개 |

NanoBanana(API 키)는 한도 API가 없어 표시하지 않음(AI Studio에서 확인). Gemini의 quota API는 공개 문서가 없는 내부 API라 바뀌면 `error:`로 보인다.

| 표시 | 뜻 |
|---|---|
| `not checked yet` | 로그인은 있지만 아직 안 읽음 → `proj usage --refresh` |
| `error: agent-usage failed: …` | 임시 컨테이너 실행 실패(예: `agent-usage`가 없는 오래된 이미지) → `proj build` 후 다시 |
| `error: loadCodeAssist: HTTP 401` 등 | 로그인 만료·API 오류 → `proj helper login gemini <이름>` |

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

Codex 작업(브랜치에 commit까지):

```bash
proj task <name> --codex "Add a one-line comment to README.md saying this is a smoke test, then commit"
```

## 한계

- 훅은 guard와 같은 문자열 검사라 마음먹은 셸은 우회할 수 있다. GitHub 브랜치 보호가 최종 차단.
- 실제 로그인·호출, 두 CLI에서 훅이 실제로 호출을 막는지, Codex Linux 샌드박스가 OrbStack에서 되는지, `proj task --codex`·헬퍼 계정 이전은 맥미니에서 미확인 (가짜 CLI 테스트: `tests/ask.test.sh`, 훅 매핑: `tests/hooks.test.sh`). 샌드박스가 안 되면 `ask-codex` 읽기 전용은 exit 4 → 탐색은 `ask-gemini`로.
