# Codex CLI (헬퍼)

프로젝트 컨테이너에서 headless로 부르는 보조 CLI. 용도: 폴더 구조 조사 보고, 버그·파일 하나에 대한 읽기 전용 검토, GPT 이미지 생성, Claude 작업 중 범위가 좁은 구현 위임, 작은 작업 통째로(`proj task --codex`). 사용 규칙은 [hub/guides/codex.md](../hub/guides/codex.md).

## 구성

| 항목 | 내용 |
|---|---|
| 설치 | 모든 이미지(`base` 상속): `@openai/codex`. `proj build`, 버전은 build arg `CODEX_VERSION` |
| 인증 | 구독 OAuth(ChatGPT 로그인)만. API 키 없음 |
| 헬퍼 계정 | Claude 계정과 따로 나열하는 Codex(ChatGPT) 로그인. 호스트 `~/.agent-hub/helpers/codex/<이름>/` (700). `proj helper ls` |
| 고르기 | 실행마다 로그인된 계정 중 가장 덜 쓴 것(`pick_helper`: 5h·주간 중 큰 쪽, 읽기 실패는 맨 나중). 정하려면 `--account <이름>`. Claude 작업 안의 `ask-codex`는 작업을 시작할 때 정한 계정(마지막으로 읽은 한도 기준) |
| 마운트 | `helpers/codex/` 전체 → 모든 프로젝트 컨테이너의 `/var/agent-hub/codex/`, 실행마다 `CODEX_HOME`으로 하나를 가리킴. 쓰기 가능 — Codex가 토큰을 그 자리에서 갱신하므로 공유는 같은 폴더 마운트로만(복사하면 갱신 때 서로 로그아웃됨). `proj ask`의 일회용 컨테이너는 고른 계정 하나만 `~/.codex`에 |

## 권한과 훅

Codex의 모든 도구 호출은 Claude 에이전트와 같은 guard 훅을 거친다: `image/hooks/cli-guard codex`가 호출을 Claude 도구 이름으로 바꿔 `guard`에 넘김. 훅 위치는 `/etc/codex/requirements.toml`의 managed `PreToolUse`(`allow_managed_hooks_only`, `onFailure = "block"`): 사용자·프로젝트 훅 무시, 신뢰 확인 불필요.

막는 것: guard 규칙 전부(`.env`, 프로젝트 밖 쓰기, 병합·기본 브랜치 push, commit 비밀값, 토큰 build arg) + `/run/secrets`·`*.pem`·`*.key`·Codex 로그인 폴더(`/var/agent-hub/codex`, 모든 계정) 접근(Claude 에이전트도 같음), Codex 설정·훅 파일 수정. 래퍼가 `GH_TOKEN`·Claude 토큰과 `AGENT_HUB_ALLOW_MERGE`를 빼므로 헬퍼는 push·병합을 못 한다(commit은 호출한 Claude가, `--task`는 Codex가 브랜치에).

출력 가리기: Codex에는 도구 출력을 바꾸는 훅을 쓰지 않으므로 Codex 모델은 명령 출력을 그대로 본다. 대신 토큰이 환경에 없고(래퍼가 뺌) `/run/secrets` 읽기와 `env`류 명령은 `guard`가 거부한다. `git.env`에 따로 넣은 비밀은 남으므로, 필요해지면 `ask-codex`에서 비밀 이름의 변수를 모두 `unset`하는 것이 가장 작은 해법이다(비밀이 필요한 테스트는 Codex로 못 돌림). `proj task --codex`의 `log.jsonl`은 `secrets stream`이 가리고, Claude가 부른 `ask-codex`의 답은 Claude의 PostToolUse 훅이 가린다. `result.md`와 `proj ask`의 `answer.md`는 래퍼가 같은 필터로 가린다.

## 로그인 (맥미니 터미널, 사용자만)

먼저 `proj build`. 로그인은 그 헬퍼 계정 폴더만 마운트한 임시 컨테이너에서 한다.

```bash
proj helper login codex main          # URL 열고 ChatGPT 로그인 → 코드 입력 (device code)
proj helper ls                        # Codex 계정, 로그인, 한도
```

- 빼기: `proj helper logout codex <이름>`(로그인 삭제, 이름 유지), `proj helper rm codex <이름>`(실행 중 작업이 없을 때 삭제).
- device code 로그인이 막혀 있으면 ChatGPT 설정 → 보안에서 켠다.
- 새 계정이나 다시 로그인한 계정은 바로 후보에 들어간다(컨테이너 재생성 불필요).
- 여러 컨테이너가 동시에 토큰을 갱신하면 드물게 다시 로그인해야 할 수 있다.
- ChatGPT 구독은 한 사람 것. 다른 사람의 프로젝트와 공유하지 않는다.

## 래퍼 (컨테이너 안, `ask-codex --help`)

| 명령 | 동작 | 기본 시간 |
|---|---|---|
| `ask-codex <prompt\|->` | `-s read-only`, 마지막 메시지만 출력. Codex 샌드박스가 안 되면 거부(exit 4). Docker 기본 seccomp에서는 안 됨 | 600초 |
| `ask-codex --confined <prompt>` | `proj ask` 전용: Codex 샌드박스 대신 읽기 전용 마운트가 쓰기를 막음. 현재 폴더에 쓸 수 있으면 거부(exit 4). 웹 검색 끔 | 600초 |
| `ask-codex --write <prompt>` | `-s danger-full-access`(컨테이너가 샌드박스, 훅이 통제). commit 안 함 | 1200초 |
| `ask-codex --image <out.png> [--ref <img>]… <설명>` | GPT 이미지 생성만(셸·파일 읽기 끔) → `<out>`(덮어쓰지 않음) | 300초 |
| `ask-codex --task [--last <file>] [--resume <thread>]` | `proj task --codex` 전용: Codex가 작업 에이전트. 전체 권한, 지시 그대로, JSON 이벤트를 stdout으로, 마지막 답은 `--last`. 스레드를 남겨 `--resume`으로 이어감 ([proj.md](proj.md) "Codex 작업") | 3600초 |

공통: 답 12 KB에서 자름(`--max-bytes`, `ASK_MAX_BYTES`), `--timeout`, `--model`, `--effort`. 프로젝트 기본값(`proj model <name> --codex`)은 `proj`가 넘기므로, Claude가 작업 안에서 부르는 `ask-codex`에는 적용되지 않는다. 종료 코드: 2 사용법, 3 로그인 없음, 4 샌드박스 없음, 124 시간 초과.

허브는 `proj ask <name> codex [--image <file>] …`, 등록하지 않은 폴더는 `proj ask codex --dir <folder> …`로 부른다(읽기 전용·이미지만, `--write` 없음). 읽기 전용 질문은 일회용 컨테이너에서 실행한다: 폴더 읽기 전용, Claude·GitHub 토큰과 Docker 접근 없음(Relay를 켠 프로젝트는 읽기 전용 Relay 키만), `--cap-drop ALL`. Codex가 실행하는 명령의 네트워크 접속은 막지 않는다. 기록: `~/.agent-hub/tasks/<name>/asks/<id>/`(`prompt.txt`, `answer.md`, 이미지), 한 줄 로그 `~/.agent-hub/ask.log`.

## Relay MCP

`proj relay <name> on`인 프로젝트에서 `ask-codex`(`--image` 제외)가 실행마다 `-c`로 등록한다. 끄면 키와 주소가 없어 등록하지 않는다.

| 항목 | 내용 |
|---|---|
| 서버 | `relay`, `<RELAY_URL>/mcp`. 응답이 없어도 실행은 계속됨 |
| 도구 | `enabled_tools`: `list_workspaces` `list_items` `search_items` `get_item` `list_manuals` `get_manual` `get_work`. 그 밖의 도구는 모델에 보이지 않음. 계정 키로 도는 `--task`만 `start_work` `add_result` 추가(`propose_change`는 허브만). 이 도구들은 승인 없이 실행(`default_tools_approval_mode`): headless에서는 승인을 물을 수 없어 호출이 취소되기 때문 |
| 어느 키 | 기본은 프로젝트의 읽기 전용 키 `/run/secrets/relay_token`. `proj task --codex`·`reply`는 그 Codex 계정에 키가 있으면(`helpers/codex/<이름>/relay.token`, 컨테이너의 `$CODEX_HOME/relay.token`) 그것을 씀. Relay에서 허브와 Codex 계정이 올린 것을 구분하기 위함. 프로젝트의 Relay가 꺼져 있으면 계정 키가 있어도 연결 안 함 |
| 키 넘기기 | 키를 읽어 Codex 프로세스의 환경변수 `AGENT_HUB_RELAY_TOKEN`으로만 넘김(`bearer_token_env_var`). 설정과 명령줄에는 변수 이름만 있고, `shell_environment_policy.exclude`로 Codex가 실행하는 명령에서는 뺌 |

## 사용량

`proj usage --refresh`가 로그인된 헬퍼 계정마다 `agent-usage`를 그 폴더만 마운트한 임시 컨테이너에서 실행(모델 호출 없음, Claude 확인과 함께 모두 동시에): `codex app-server`의 `account/rateLimits/read`(ChatGPT 플랜 5h·주간). `proj usage`·`proj helper ls`가 `codex (plus)  5h 12% (until …)  7d 40%`처럼 보여 줌. 결과 `~/.agent-hub/usage/helpers/codex.<이름>.jsonl`.

| 표시 | 뜻 |
|---|---|
| `not checked yet` | 로그인은 있지만 아직 안 읽음 → `proj usage --refresh` |
| `error: agent-usage failed: …` | 임시 컨테이너 실행 실패(예: `agent-usage`가 없는 오래된 이미지) → `proj build` 후 다시 |

## 스모크 테스트

```bash
proj ask <name> codex "Reply with exactly: ok"
```

```bash
proj ask <name> codex --image smoke.png "a small blue square"
```

컨테이너 안(`proj shell <name>`): `ask-codex "Reply with exactly: ok"`.

Codex 작업(브랜치에 commit까지):

```bash
proj task <name> --codex "Add a one-line comment to README.md saying this is a smoke test, then commit"
```

## 한계

- 모든 Codex 로그인이 모든 프로젝트 컨테이너에 있다. 훅이 접근을 막고 출력에서 토큰을 가리지만 완전한 차단은 아니다 (사용자가 받아들임).
- 계정 Relay 키는 쓰기가 되고, 그 계정을 쓰는 모든 프로젝트의 공간에 미친다. 키 파일도 로그인처럼 모든 프로젝트 컨테이너에 있다 (사용자가 받아들임).
- 훅은 guard와 같은 문자열 검사라 마음먹은 셸은 우회할 수 있다. GitHub 브랜치 보호가 최종 차단.
- 실제 로그인·호출, 훅이 실제로 호출을 막는지, `proj ask`의 일회용 컨테이너, `proj task --codex`·헬퍼 계정 이전은 맥미니에서 미확인 (가짜 CLI 테스트: `tests/ask.test.sh`, 훅 매핑: `tests/hooks.test.sh`). 작업 안에서 부르는 읽기 전용 `ask-codex`는 컨테이너에서 Codex 샌드박스가 안 되면 exit 4 → Claude가 직접 탐색.
