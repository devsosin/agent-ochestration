# Gemini CLI · Codex CLI (헬퍼)

프로젝트 컨테이너에서 headless로 부르는 보조 CLI. 용도: 웹·마케팅 자료조사(Gemini), 이미지 생성·에셋(Codex), Claude 작업 중 파일 탐색·범위가 좁은 구현 위임. 사용 규칙은 [hub/CLAUDE.md](../hub/CLAUDE.md) "Gemini and Codex helpers".

## 구성

| 항목 | 내용 |
|---|---|
| 설치 | 모든 이미지(`base` 상속): `@google/gemini-cli`, `@openai/codex` (`proj build`, 버전은 build arg `GEMINI_CLI_VERSION`·`CODEX_VERSION`, 기본 `latest`) |
| 인증 | 구독 OAuth만 (API 키 안 씀). 계정 별칭마다 Google 로그인·ChatGPT 로그인 하나씩 |
| 보관 | 호스트 `~/.agent-hub/accounts/<alias>/gemini/`, `…/codex/` (700). 이미지에는 없음, git에도 없음 |
| 마운트 | `compose/project.yml`: `${ACCOUNT_DIR}/gemini` → `/home/node/.gemini`, `${ACCOUNT_DIR}/codex` → `/home/node/.codex`. 쓰기 가능 — 두 CLI가 토큰을 그 자리에서 갱신하기 때문 (읽기 전용이면 만료 후 실패) |
| 호스트 imagegen | 별개. 호스트 `~/.codex` 로그인은 imagegen MCP 전용으로 그대로 |
| `.env` 변수 | 추가 없음. 프로젝트 env 파일의 기존 `ACCOUNT_DIR`로 경로가 정해짐 |
| 시스템 설정 | `/etc/gemini-cli/settings.json`(Google 로그인 선택, 자동 업데이트 끔), `/etc/agent-hub/gemini-policy.toml`(plan 모드에서 검색·`web_fetch` 허용, plan 모드 이탈 금지) |

## 로그인 (맥미니 터미널, 사용자만)

이미지가 먼저 있어야 한다: `proj build`. 로그인은 그 계정 폴더만 마운트한 임시 컨테이너에서 한다.

```bash
proj account login sosin codex     # URL 열고 ChatGPT 로그인 → 코드 입력 (device code)
proj account login sosin gemini    # "Login with Google" → URL 열고 로그인 → 코드 붙여 넣기 → /quit
proj account login sosin status    # gemini=yes codex=yes  (proj account ls에도 표시)
```

- Codex device code 로그인이 막혀 있으면 ChatGPT 설정 → 보안에서 device code 로그인을 켠다.
- 실행 중인 컨테이너도 다음 호출부터 새 로그인을 쓴다 (바인드 마운트, 재생성 불필요). 처음 한 번은 `proj up <name>`으로 마운트가 들어간 컨테이너를 만든다.
- 같은 계정의 프로젝트들이 로그인을 함께 쓴다. 갱신이 겹치면 드물게 다시 로그인해야 할 수 있다.

## 래퍼 (컨테이너 안, `--help`)

| 명령 | 동작 | 기본 제한 |
|---|---|---|
| `ask-gemini <prompt\|->` | `gemini -p` plan 모드(읽기·grep·검색·`web_fetch`, 셸·수정 없음). `/refs/*` 자동 포함. 답만 출력 | 300초 |
| `ask-codex <prompt\|->` | `codex exec -s read-only --ephemeral`, 마지막 메시지만 출력. Codex 샌드박스가 안 되면 거부(exit 4) | 600초 |
| `ask-codex --write <prompt>` | `-s workspace-write`, 현재 폴더만 수정, commit·push 금지 지시. 샌드박스가 안 되면 컨테이너를 샌드박스로 보고 실행 | 1200초 |
| `ask-codex --image <out.png> [--ref <img>]… <설명>` | 이미지 생성만(셸·파일 읽기 끔) → `<out>`에 저장, 덮어쓰지 않음 | 300초 |

공통: 답 12 KB에서 자름(`--max-bytes`, `ASK_MAX_BYTES`), `--timeout`, `--model`. `GH_TOKEN`·Claude·knowledge 토큰은 CLI 환경에서 뺀다. 종료 코드: 2 사용법, 3 로그인 없음, 4 샌드박스 없음, 124 시간 초과.

허브는 `proj ask <name> gemini|codex …`로 같은 래퍼를 부른다(읽기 전용, `--write` 없음). 기록: `~/.agent-hub/tasks/<name>/asks/<id>/`(`prompt.txt`, `answer.md`, 이미지), 한 줄 로그 `~/.agent-hub/ask.log`.

## 스모크 테스트

```bash
proj ask <name> gemini "Reply with exactly: ok"
```

```bash
proj ask <name> codex "Reply with exactly: ok"
```

컨테이너 안(`proj shell <name>`): `ask-gemini "Reply with exactly: ok"`, `ask-codex "Reply with exactly: ok"`.

## 한계

- Codex `--write`의 명령은 Claude guard 훅을 거치지 않는다(`.env`·병합 차단은 프롬프트 지시뿐). 커밋은 호출한 Claude 에이전트가 하므로 commit 전 비밀값 검사는 그대로 적용된다.
- Codex Linux 샌드박스가 OrbStack 컨테이너에서 되는지는 맥미니에서 미확인. 안 되면 `ask-codex`(읽기 전용)는 exit 4 → 탐색은 `ask-gemini`로.
- 실제 로그인·호출은 맥미니에서 미확인 (가짜 CLI 테스트: `tests/ask.test.sh`).
