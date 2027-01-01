# proj 명령

`bin/proj` — 맥미니 호스트에서 실행한다. 저장소의 `bin`을 PATH에 추가해 두면 `proj`로 쓴다. 고칠 때 볼 파일은 맨 아래 "코드 구성".

## 명령

도움말도 같은 묶음이다. 한 명령만 보기: `proj help <command>` 또는 `proj <command> --help`.

### 작업

| 명령 | 하는 일 |
|---|---|
| `proj task <name> [--repo <folder>] [--worktree] [--from <task\|branch>] [--model <model>] [--account <alias>] [--size small\|large] [--over-limit] [--queue] [--merge \| --codex [--effort <level>]] <지시…\|->` | 체크아웃에 기본 브랜치(`--from`이면 그 작업의 브랜치)에서 새 브랜치 `agent/<id>`를 만들고 `claude -p` 백그라운드 실행. `--worktree`는 `.worktrees/<id>`에서 실행(병렬용). 워크스페이스는 `--repo`로 저장소를 고르고, 없으면 루트에서 실행. 그 폴더(또는 프로젝트 폴더)가 없으면 컨테이너를 띄우기 전에 폴더 이름과 남은 저장소 목록으로 거부. `proj status <task>`는 없어진 작업 폴더에 `(gone)` 표시. `-`는 표준입력에서 지시를 읽음. `--merge`는 사용자가 병합을 요청한 작업(PR 병합, 원격 없는 저장소는 기본 브랜치로 로컬 `git merge` 허용). `--codex`는 Claude 대신 Codex가 작업(아래 "Codex 작업"). `--model`은 이 작업과 그 `reply`에만 쓰는 Claude 모델(`opus`·`sonnet`·`haiku` alias 또는 전체 이름, `meta`의 `MODEL`), 없으면 `proj model` 값. `--codex`와 같이 못 씀. 이름은 검증하지 않음. `--account`는 이 작업과 그 `reply`에 쓰는 계정(`--codex`면 Codex 계정), 없으면 `proj`가 가장 여유 있는 계정을 고름 (아래 "계정별 자리와 대기열") |
| `proj reply <task> [--account <alias>] [--size small\|large] [--over-limit] [--queue] [--model <model>] [--effort <level>] <지시…\|->` | 같은 세션을 이어서 실행 (`--resume`). `--account`는 이번부터 그 작업의 계정을 바꿈(한도에 걸린 작업을 다른 계정으로 이어 가기). Codex 작업은 대화가 그 계정에만 있어 못 바꿈. `--model`·`--effort`는 Codex 작업만(이번부터 계속 적용). 체크아웃이 다른 브랜치로 옮겨 갔으면 변경이 없을 때 작업 브랜치로 다시 전환. 세션 파일이나 작업 폴더가 없으면 실행하지 않고 `--from`을 안내 |
| `proj queue [rm <id>]` | 자리를 기다리는 작업 목록 / 하나 빼기 (아래 "계정별 자리와 대기열") |
| `proj wait <task\|대기 id> [초]` | 작업이 끝날 때까지 기다렸다가 `status` 출력 (기본 1800초, 넘으면 종료 코드 3). 메인 에이전트는 이것으로 기다림 |
| `proj status [name] [--all]` | 첫 줄에 전체 실행 중 작업 수와 한도(`tasks running 1/4 (MAX_TASKS)`), 이어서 실행 중 작업, 마지막에 끝난 10개(끝난 순서), 대기 중 작업. 한 줄에 상태·마지막 실행의 계정·context·크기·모델·비용·지시 첫 줄. 이름을 주면 그 프로젝트만, `--all`은 끝난 작업 전부. 삭제된 프로젝트는 제외 |
| `proj status <task> [<task>…]` | 하나면 상태·계정·모델(마지막 실행에서 Claude가 보고한 실제 모델)·context·비용·결과 보고, 여럿이면 위와 같은 한 줄씩. context는 메인 에이전트의 마지막 답변 때 입력 토큰(`input` + `cache_read` + `cache_creation`, `184k`처럼 표시)으로, `reply`로 이어 갈지 `--from`으로 새로 시작할지 정하는 데 씀. Codex 작업은 `-`. 압축된 로그의 모델·비용은 목록에서 `-` |
| `proj logs <task> [--all\|-f]` | 에이전트(Claude 또는 Codex)의 메시지와 도구 호출 중 마지막 40개 (`--all` 전부, `-f` 실시간, 작업이 끝나면 멈춤) |
| `proj diff <task>` | 커밋 안 된 변경, base 이후 작업 브랜치 커밋, diffstat, VS Code로 여는 경로 |
| `proj transcript <task>` | 대화 기록 `transcript.md`를 만들고 경로를 출력 (진행 중이면 그 시점까지). 다른 명령은 만들지 않음. 아래 "대화 기록" |
| `proj close <task>` | 체크아웃 작업: 아무것도 지우지 않음. 작업 브랜치에 있고 변경이 없으면(추적하지 않는 파일만 있는 것은 괜찮음) 기본 브랜치로 돌아감. worktree 작업: worktree 삭제(브랜치 유지), 커밋 안 된 변경이 있으면 거부 |
| `proj clean [name] [--dry-run]` | merge된 worktree를 지금 모두 정리하고 남긴 것은 이유를 출력. 끝난 지 `LOG_DAYS`일 넘은 작업의 로그 압축·세션 삭제, 큰 `heavy.log` 교체도 함. `--dry-run`은 목록만. 평소에는 자동 (아래 "worktree 정리", "로그 정리") |
| `proj ask <name> codex [--repo <folder>] [--image <file.png> [--ref <path>]…] [--timeout 초] [--account <이름>] [--model <model>] [--effort <level>] <지시…\|->` | 질문마다 일회용 컨테이너에서 `ask-codex`를 한 번 실행하고 답을 출력. 프로젝트 폴더와 `/refs`만 읽기 전용으로 보이고 토큰·Docker 접근은 없음(Relay를 켠 프로젝트는 그 읽기 전용 키만 들어가 `relay` 명령과 MCP를 씀). Codex 계정은 가장 덜 쓴 것 하나만 들어감(작업 아님, `MAX_TASKS`·Claude 한도와 무관). `--image`는 프로젝트 컨테이너에서 GPT 이미지를 만들어 ask 폴더에 저장(컨테이너에서 `/var/agent-hub/tasks/asks/<id>/`). Codex의 도구 호출은 guard 훅을 거침. 기록 `tasks/<name>/asks/<id>/`, `~/.agent-hub/ask.log` |
| `proj ask codex --dir <folder> [--timeout 초] [--account <이름>] [--model <model>] [--effort <level>] <지시…\|->` | 프로젝트로 등록하지 않은 폴더를 같은 방식으로 탐색. `WORKSPACE_ROOT`나 `ASK_DIRS` 안의 폴더만 되고, 홈 전체·홈의 숨김 폴더·`~/.agent-hub`는 거부. 기록 `tasks/_/asks/<id>/` |

### 프로젝트

| 명령 | 하는 일 |
|---|---|
| `proj ls` | 프로젝트, 종류(`repo`/`ws`, 폴더가 없으면 `gone`), 컨테이너 상태, 실행 중 작업 수, 별칭. 그 아래 작업마다 `- <task>  in progress\|in queue  <계정>  <크기>` (대기 중이면 대기 id, 계정이 정해지지 않았으면 `any`). 크기는 예상 사용량(`small`/`large`, 아래 "계정별 자리와 대기열"), Codex 작업은 `codex:<이름>`만 |
| `proj new <name> [--repo URL\|owner/name] [--alias 별칭] [--image I] [--mem 6g] [--profile dev\|marketing]` | `$WORKSPACE_ROOT/<name>`을 clone(`owner/name`은 호스트 `gh`로, 비공개 포함)·새로 만들기(빈 초기 커밋)·기존 폴더 등록 후 컨테이너 시작. 이미지를 안 주면 코드로 고름(아래 "이미지"), 마케팅 프로필은 `base`. 프로필 기본 `dev` (아래 "권한·훅 프로필") |
| `proj new <name> --create [--public]` | 위와 같이 새로 만들고, 호스트 `gh`로 GitHub 저장소(기본 비공개)를 만들어 `origin`으로 push |
| `proj new <name> --workspace` | 여러 저장소를 담는 빈 워크스페이스 폴더 (루트는 git 저장소가 아님) |
| `proj add <ws> <folder> [--repo URL\|owner/name \| --create [--public]]` | 워크스페이스에 저장소 추가: clone 또는 새로 만들기(+GitHub). 그 저장소에 필요한 이미지로 넓힘(예: rust + 프론트 → `rust-web`, 실행 중 작업이 없을 때) |
| 이미 있는 저장소 (`--repo`) | 이름이 달라도 `origin` 주소로 찾아, `new`는 그 폴더를 열고(등록이 빠졌으면 등록) `add`는 위치를 알려 줌. 하나 더 둘 때만 `--allow-copy` |
| `proj up` / `down` / `shell <name>` | 시작 / 중지(컨테이너 삭제, 볼륨 유지. 에이전트가 띄운 컨테이너는 멈추기만) / 컨테이너 셸(Claude·Codex 계정은 작업처럼 고름, `--account <alias>`로 정함) |
| `proj rm <name> [--purge] [--yes]` | 컨테이너와 Claude 설정 볼륨, 에이전트가 띄운 컨테이너·네트워크·볼륨(라벨 `agent-hub.project=<name>`, DB 데이터 포함) 삭제, 폴더·작업 기록·플러그인 설정은 남김(같은 이름으로 `proj new` 하면 플러그인과 옵션이 다시 적용되고 목록을 출력). `--purge`는 폴더·플러그인 설정·작업 기록·대화 기록(`sessions/<name>`)까지 삭제하되 커밋 안 된 변경이나 원격에 없는 커밋이 있으면 거부. 확인은 터미널에서 직접 답하거나 `--yes` (파이프로 넣은 `y`는 거부) |

### 프로젝트 설정

| 명령 | 하는 일 |
|---|---|
| `proj alias <name> <별칭>` | 메인 에이전트가 알아듣는 이름 지정 (예: `스모크`). `proj new --alias`로도 지정 |
| `proj image <name> <image>` | 이미지 바꾸고 컨테이너 재생성 (실행 중 작업이 있으면 거부). rust 계열이면 rust-analyzer LSP 플러그인을 켜고, 아니면 끔 |
| `proj build-dir <name> [<folder>…\|off]` | Rust 프로젝트가 프로젝트 폴더 밖 `/usr/local/cargo/<folder>`에 두는 빌드 결과를 프로젝트 전용 볼륨(`proj-<name>_build-<folder>`)에 유지. 컨테이너를 다시 만들어도 남음 (아래 "빌드 폴더"). 이름만 주면 목록 |
| `proj model <name> [model\|-]` | 그 프로젝트 작업에 쓸 모델 (`-`는 기본값). 다음 작업부터 적용, 재시작 없음. 한 작업만 바꾸려면 `proj task --model` |
| `proj model <name> --codex [model\|-] [--effort <level>\|-]` | 그 프로젝트의 Codex 작업과 `proj ask`에 쓸 모델과 추론 강도 (`-`는 Codex 기본값, 인자 없으면 표시) |
| `proj profile <name> [dev\|marketing]` | 권한·훅 프로필 보기 / 바꾸기 (다음 작업부터) |
| `proj plugin source add <owner/repo\|URL>` / `update [marketplace]` / `ls` | 플러그인 마켓플레이스 저장소를 `~/.agent-hub/plugins/<marketplace.json의 name>/`에 clone / `git pull --ff-only` / 목록 (아래 "플러그인") |
| `proj plugin <name> add <plugin@marketplace> [--env KEY=VALUE …]` / `rm <plugin@marketplace>` / `ls` | 그 프로젝트에서 플러그인 켜기(옵션은 `env`, `KEY=`는 그 키 삭제) / 끄기 / 목록. `proj plugin ls`는 모든 프로젝트. `ls <name>`은 컨테이너가 떠 있으면 실제로 로드되는 폴더(`loads:`)도 보여 줌 |
| `proj ref add <name> <owner/repo\|URL>` / `rm <name> <repo>` | 참고 저장소를 `$WORKSPACE_ROOT/refs/<repo>`에 clone(있으면 재사용)하고 그 프로젝트 컨테이너 `/refs/<repo>`에 읽기 전용 마운트 / 마운트 해제(clone은 남김). 컨테이너를 다시 만들므로 실행 중 작업이 있으면 거부 (아래 "참고 저장소") |
| `proj ref ls [name]` / `update [repo]` | clone 목록(마지막 커밋, 쓰는 프로젝트) 또는 그 프로젝트의 참고 저장소 / 호스트에서 `git pull --ff-only` |
| `proj relay <name>… on` / `off`, `proj relay` | 프로젝트 에이전트가 Relay를 읽게 함(읽기 전용 키를 한 번 입력해 여러 프로젝트에. 터미널에서 사용자만) / 끔 / 켠 프로젝트 목록. 컨테이너를 다시 만들므로 실행 중 작업이 있으면 거부 |
| `proj actions <name> [--repo <folder>]` | 워크플로(`.github/workflows/*.yml`)가 읽는 `vars.*`·`secrets.*` 이름과 GitHub에 등록된 이름(저장소, Environment, 조직 공유)을 호스트 `gh`로 비교. 이름만 읽고 값은 읽지 않음. `ok` / `MISSING`(미등록) / `WRONG`(variable↔secret 반대로 등록, variable을 secret으로 넣으면 빈 값) / `default`(`vars.X \|\| 'app'`, `!= ''`처럼 선택 항목). `MISSING`·`WRONG`이 있으면 exit 1. 주석 안 예시 이름은 무시 |

### 계정·사용량

| 명령 | 하는 일 |
|---|---|
| `proj usage [--refresh]` | `claude`: Claude 계정별 5시간·7일 한도 사용률과 초기화 시각, 허브가 쓰는 계정은 `(hub)`. `codex`: 헬퍼 계정별 ChatGPT 플랜 한도(5h·주간). 로그인했지만 아직 안 읽었으면 `not checked yet`, 읽기 실패(오래된 이미지 등)는 `error:`로 표시. `--refresh`는 Claude 계정마다 아주 짧은 요청(Haiku, 약 900토큰), 헬퍼 계정은 모델 호출 없이 한도만 읽음(모든 계정을 동시에)(`agent-usage`를 임시 컨테이너에서, 로그인이 있는 것만). 결과 `~/.agent-hub/usage/helpers/<tool>.<이름>.jsonl` |
| `proj account add <alias>` / `ls` | Claude 토큰 저장(터미널에서 사용자만) / 계정별 한도 ([accounts.md](accounts.md)) |
| `proj github [set \| use <alias>]` | 모든 프로젝트가 함께 쓰는 GitHub 토큰과 커밋 이름 보기(값은 안 보임) / 입력 / 예전에 계정에 넣어 둔 것 중 고르기. `set`·`use`는 터미널에서 사용자만 ([accounts.md](accounts.md) "GitHub 토큰") |
| `proj helper ls` | Codex(ChatGPT) 계정별 로그인 여부, 마지막으로 읽은 플랜 한도 |
| `proj helper login codex <이름>` | 헬퍼 계정 로그인(없으면 만듦). 그 폴더만 마운트한 임시 컨테이너에서 device code 로그인 → `~/.agent-hub/helpers/<tool>/<이름>/`. 터미널에서 사용자만 |
| `proj helper logout codex <이름>` | 로그인 파일 삭제(`codex logout`으로 토큰도 폐기). 이름은 남음. 다음 실행부터 고르지 않음 |
| `proj helper relay codex <이름> on` / `off`, `proj helper relay` | 그 Codex 계정만의 Relay 키 등록 / 삭제 / 키가 있는 계정 목록. Relay를 켠 프로젝트의 `proj task --codex`가 이 키로 작업과 결과를 올림(`start_work`, `add_result`). 허브 키, 프로젝트 키, 다른 계정의 키는 거부. 다음 실행부터 적용, 컨테이너 재생성 없음. 터미널에서 사용자만 |
| `proj helper rm codex <이름>` | 헬퍼 계정 삭제. 그 계정으로 실행 중인 작업이 있으면 거부 |

### 이 머신

| 명령 | 하는 일 |
|---|---|
| `proj build` | 이미지 `agent-hub:base`, `web`, `rust`, `rust-web`, `dockerproxy` 빌드 (Claude Code 업데이트도 이것으로: npm의 최신 버전 번호를 build arg로 넘겨 캐시된 옛 버전을 쓰지 않음. 반영은 `proj up <name>`). 코드에 맞지 않는 이미지를 쓰는 프로젝트는 `proj image` 명령을 안내 (아래 "이미지"). 이미지에 `agent-hub.image-rev`(빌드한 `image/` 폴더의 git tree) 라벨을 붙임 → 작업 시작과 `proj plugin <name> ls`가 컨테이너 이미지가 이 checkout보다 오래됐으면 경고(`git pull` 뒤 `image/`가 바뀌었으면 `proj build` 후 `proj up <name>`). 끝나면 새 이미지로 바뀌어 태그가 없어진 agent-hub 이미지(`agent-hub.image-rev` label, 컨테이너가 쓰는 것은 남음)를 지우고, build cache를 20 GB로 제한(builder 전체, 오래 안 쓴 것부터). 볼륨은 건드리지 않음 |
| `proj hub init` / `login` / `run` / `install` / `uninstall` / `status` | 메인 에이전트 관리 (아래 "메인 에이전트") |
| `proj idle [시간]` / `idle install [시간]` / `idle uninstall` | 작업·셸·활동이 없는 지 N시간(기본 3) 지난 컨테이너 중지. 에이전트가 띄운 컨테이너(DB 등)는 활동으로 보지 않고 함께 멈춤. `install`은 30분마다 실행하도록 launchd 등록. 멈춘 컨테이너는 다음 작업이나 `proj up`에서 다시 켜짐. merge된 worktree와 오래된 로그 정리도 함께 함 |

## Codex 작업

`proj task <name> --codex <지시>`: 허브가 작은 작업을 Claude 한도를 쓰지 않고 Codex에 바로 맡긴다.

| 항목 | 내용 |
|---|---|
| 실행 | 프로젝트 컨테이너에서 `ask-codex --task`(`codex exec`, 전체 권한, 컨테이너가 샌드박스). 모든 도구 호출은 guard 훅을 거침 |
| 계정 | 로그인된 Codex 계정 중 가장 덜 쓴 것, 또는 `--account <이름>`. 없거나 로그아웃이면 흔적 없이 거부 |
| 브랜치 | Claude 작업과 같음: `agent/<id>`(또는 `--worktree`, `--from`, `--repo`). Codex가 그 브랜치에 commit. 병합·push·PR은 하지 않음, `--merge`와 같이 못 씀 |
| 한도 | Claude `USAGE_MAX` 검사 대신 그 Codex 계정의 플랜 한도(30분보다 오래되면 먼저 다시 읽음)가 `USAGE_MAX` 이상이면 거부. `MAX_TASKS`에는 포함 |
| 기록 | `meta`에 `AGENT=codex`, `HELPER=<Codex 계정>`. `log.jsonl`은 Codex JSON 이벤트, 마지막 답은 `result.md`. `status`는 토큰 수와 답, `logs`는 명령·편집·메시지, `transcript.md`는 지시와 단계 |
| 모델 | `--model <gpt-…>`, `--effort <low\|medium\|high…>` > 프로젝트 기본값(`proj model <name> --codex`) > Codex 기본값. 작업에 정한 값은 `reply`에도 유지되고 `reply --model`·`--effort`로 바꿈. 이름이 맞는지는 Codex가 판단. `status`의 `model`·`effort`는 Codex의 스레드 기록(`CODEX_HOME/sessions`)에 남은 마지막 턴의 값. 추론 강도를 정하지 않았으면 `default` |
| 이어가기 | `proj reply <task>`가 같은 Codex 스레드를 이어감(`codex exec resume`). 스레드는 그 Codex 계정 폴더에 저장 |
| 시간 | 기본 3600초(`ASK_CODEX_TASK_TIMEOUT`) |

프로젝트 에이전트(Claude)는 작업 안에서 `ask-codex`(읽기 전용, `--write`, `--image`)로 Codex를 부른다. 계정은 작업을 시작할 때 가장 덜 쓴 것으로 정해지고 그 실행 동안 바뀌지 않는다.

## 프로젝트 종류

| 종류 | 만들기 | 작업 위치 | 동시 실행 |
|---|---|---|---|
| `repo` 저장소 하나 | `proj new <name> --repo …` / `--create` | 체크아웃 `<repo>` (브랜치 `agent/<id>`) | 하나씩. `--worktree`면 가능 |
| `ws` 워크스페이스 | `proj new <name> --workspace` + `proj add …` | `--repo <folder>`: `<ws>/<folder>` (루트·저장소 CLAUDE.md 모두 읽힘) | 저장소마다 하나씩. `--worktree`면 가능 |
| | | `--repo` 없이: 워크스페이스 루트 (여러 저장소·루트 문서) | 같은 폴더에서 하나씩 |

프로젝트 하나에 에이전트 하나라서, worktree 없이 폴더를 직접 고치는 작업은 같은 폴더(또는 그 상위·하위 폴더)에서 실행 중인 작업이 있거나 체크아웃에 수정했거나 staged인 파일이 있으면 거부합니다. 추적하지 않는 파일만 있으면 시작하고, 그중 새 브랜치가 덮어쓸 파일(`.gitignore`된 것 포함)이 있을 때만 거부합니다. 병렬이 꼭 필요하면 `--worktree`. `proj rm --purge`는 워크스페이스의 각 저장소를 검사하고, 저장소 밖 루트 파일(CLAUDE.md, docs 등)이 있으면 거부합니다.

## 작업 흐름

1. `proj task app "로그인 API에 rate limit 추가"` → 작업 ID(예: `261118-130303-4821`, 시각 + 무작위 4자리, 디렉터리 생성으로 선점해 같은 초에 여러 작업이 들어와도 겹치지 않음)
   - 커밋이 있는 저장소: 체크아웃에서 기본 브랜치(`origin/HEAD`, 없으면 `main`)로부터 `agent/<id>`를 만들어 전환하고 실행. 커밋까지 하고 push·PR은 지시할 때만. 이전 작업 브랜치에 남아 있어도 새 작업은 기본 브랜치에서 시작.
   - 시작 전 호스트에서 `git fetch origin` + `git remote set-head origin --auto`: 원격에서 default branch를 바꾸면 따라가고(로컬에 없으면 만듦), 로컬 기본 브랜치가 뒤처졌으면 `origin/<기본>`에서 갈라 나온 뒤 로컬도 fast-forward. `agent/<id>`에는 upstream을 걸지 않음. 원격이 없으면 건너뛰고, fetch 실패·로컬과 원격이 갈라진 경우는 경고 후 로컬 기본 브랜치에서 시작. `--from`은 fetch하지 않음.
   - 에이전트가 서브에이전트로 병렬 작업을 나누면 서브에이전트마다 worktree 격리(`isolation: worktree`, `.claude/worktrees/`)를 쓰도록 시스템 프롬프트로 안내.
   - 모든 작업에 시스템 프롬프트로 안내: 서브에이전트는 foreground 로 실행하고 기다림(턴 종료 시 중단·미커밋 worktree 남음), 끝내기 전에 작업이 만든 스크래치 컨테이너·임시 파일 정리(`target/`·`node_modules`·`.pnpm-store`는 남김), 빌드·테스트는 차례를 기다릴 수 있으니 제한 시간을 길게, 임시 파일 이름에 작업 id 포함 또는 `mktemp`(병렬 작업이 `/tmp` 공유).
   - `--worktree`: `.worktrees/<id>`에 같은 브랜치를 만들고 거기서 실행(같은 프로젝트 병렬 작업용). `--from <작업>`과 함께면 그 작업의 worktree와 브랜치를 그대로 이어 씀(빌드 결과 재사용). 실행 중인 작업이 있거나, 추적 중인 파일에 커밋 안 된 변경이 있거나, 잠겨 있으면 이유를 알리고 새 worktree.
   - 커밋이 없는 저장소·워크스페이스 루트: 폴더에서 바로 실행하고 브랜치를 만들지 않음.
2. `proj status` / `proj logs <id> -f`로 진행 확인.
3. `proj diff <id>` → VS Code로 프로젝트 폴더(`--worktree`면 worktree)를 열어 diff 확인.
4. 고칠 점은 `proj reply <id> "…"`(같은 세션). 대화는 새로 시작하되 그 결과에서 이어 가려면 `proj task <name> --from <id> "…"`(새 세션, 그 브랜치에서 딴 새 브랜치). 끝나면 PR은 `proj reply <id> "harness github-pr로 PR 올려줘"`, 정리는 `proj close <id>`.

### worktree 정리

`proj idle install`을 해 두면 6시간마다 뒤에서 정리하므로 작업이 기다리지 않는다. 대상은 프로젝트 저장소의 `.worktrees/`(작업)와 `.claude/worktrees/`(서브에이전트).

| 항목 | 내용 |
|---|---|
| 지우는 조건 | 커밋이 원격 기본 브랜치에 있거나 merge된 PR의 마지막 커밋과 같고(호스트 `gh`로 확인, squash 포함), `CLEAN_HOURS` 동안 쓰지 않음 |
| 남기는 것 | 커밋 안 된 변경(merge됐으면 `proj clean`이 바뀐 파일을 10개까지 보여 줌. 자동으로 지우지 않으니 확인하고 커밋하거나 버린 뒤 다시 실행), merge 안 됨, 실행 중 작업의 폴더, 잠긴 worktree, 안에 다른 worktree가 있는 폴더 |
| 사라지는 것 | 폴더와 그 안의 git이 무시하는 파일(`target/`, `node_modules`, 폴더에 따로 둔 `.env`). 브랜치와 작업 기록은 남음 |
| 되돌리기 | 지운 작업에 `proj reply`를 하면 브랜치에서 폴더를 다시 만들어 이어 감 |

### 빌드 폴더

`target/`은 프로젝트 폴더(호스트)에 있어서 원래 남는다. cargo `build.build-dir`로 폴더 밖에 빌드하는 프로젝트만 `proj build-dir`로 볼륨에 둔다.

| 항목 | 내용 |
|---|---|
| 켤 때 | 컨테이너를 한 번 다시 만듦(실행 중 작업이 있으면 거부). 그때까지의 빌드 결과는 옮기지 않음 |
| 폴더 | 체크아웃과 worktree마다 하나씩(`{workspace-path-hash}`), 각각 수 GB. 새 worktree는 처음부터 빌드하므로 이어 가는 작업은 `--from <작업> --worktree` |
| 정리 | `proj idle`이 하루 한 번, `BUILD_DAYS`(기본 3)일 동안 읽거나 쓰지 않은 `<16진수 2자>/<14자>` 폴더만 지움. 다른 파일은 그대로 (기록은 `idle.log`) |
| 삭제 | `proj rm`이 볼륨까지 지움. `off`나 목록에서 빼면 볼륨은 남고 지우는 명령을 알려 줌 |

### 로그 정리

`proj idle`이 worktree 정리와 같이 6시간마다 한다. `proj rm`으로 뺀 프로젝트의 남은 작업 기록도 대상.

| 항목 | 내용 |
|---|---|
| 작업 로그 | 끝난 지 `LOG_DAYS`일(기본 30, `0`이면 끔) 넘은 작업의 `log.jsonl`을 `log.jsonl.gz`로 압축. `status`·`logs`·`transcript`는 그대로 읽음 |
| 세션 파일 | 같은 작업의 `sessions/<name>/<cwd>/<session_id>.jsonl`과 `<session_id>/`를 삭제. 여러 작업이 함께 쓰는 `<cwd>` 폴더와 프로젝트 메모리는 남김. **되돌릴 수 없음** |
| 그 뒤 | `proj reply`는 안 됨(`--from`으로 새로 시작. Codex 작업은 됨). `proj transcript`는 전에 만든 것이 있으면 그것을, 없으면 로그의 단계 목록을 씀 |
| `heavy.log` | 5 MB를 넘으면 `heavy.log.1`로 바꿈(이전 것 하나만 남김) |
| 대기 시간 예상 파일(`<차례>.times`) | `heavy`가 200줄을 넘으면 마지막 20줄만 남김 |
| 대상 아님 | 종료 기록이 없는 작업(`running`, `lost`) |

## 메인 에이전트 (hub)

호스트에서 `claude remote-control`로 상시 대기하며, 폰·브라우저 채팅으로 받은 지시를 `proj`로 나눠 맡긴다. 운영 지침은 `hub/CLAUDE.md`, 권한은 `hub/settings.json`(proj·읽기 전용 git/gh, 이미지·HTML 게시용 Artifact 도구(`mcp__claude-artifacts__*` 중 삭제를 뺀 조회·게시)만 허용, 계정 폴더 읽기와 docker 직접 실행 금지). `proj hub run`이 그 안의 `~/workspace`·`~/.agent-hub`를 설정한 경로로 바꿔 `~/.agent-hub/hub-settings.json`으로 넘긴다.

| 순서 | 명령 | 비고 |
|---|---|---|
| 1 | `~/.agent-hub/config`에 `HUB_ACCOUNT=sosin` | 정식 로그인할 계정 |
| 2 | `proj hub init` | `~/.agent-hub/hub/`에 `CLAUDE.md` 링크 |
| 3 | `proj hub login` | `~/.claude-<alias>`로 claude 실행 → 폴더 신뢰, `/login` |
| 4 | `proj hub run` | 처음 한 번은 터미널에서: Remote Control 활성화 확인에 `y` |
| 5 | `proj hub install` | launchd 등록 (로그인 시 시작, 꺼지면 30초 후 재시작). 로그: `~/.agent-hub/hub/hub.log` |

접속: claude.ai/code 또는 Claude 앱의 세션 목록에서 `hub`. 앱에서 새 세션을 열면 같은 hub에 채팅방이 하나 더 생긴다(Remote Control 서버 모드). 작업 상태는 `proj`로 모든 세션이 공유한다.

### HUB.md (프로젝트별 사용자 지침)

사용자가 같은 말을 다시 하지 않도록, 허브가 지시할 때 필요한 것만 프로젝트마다 한 파일에 둔다: `~/.agent-hub/hub/projects/<name>/HUB.md`. 허브가 직접 쓰고(권한도 이 폴더만 허용), 모든 채팅과 계정이 같은 파일을 본다. 프로젝트 checkout 안에 두지 않는 이유: 커밋해 두면 고칠 때마다 `proj task`가 거부하고, 브랜치를 바꿀 때 내용이 되돌아간다. 구성은 `현재`, `중요하게 말한 것`, `지시에 필요한 지식` 세 가지. 기록이 아니라 최신 상태라서 날짜·이력·결정 목록을 쌓지 않고, 바뀐 줄은 고쳐 쓰고 필요 없어진 줄은 지운다. 프로젝트 폴더에 이미 있는 `HUB.md`는 처음 지시할 때 알려 주고, 유효한 지침을 옮기게 한다.

| hook (`hub/hooks/hub-notes`) | 동작 |
|---|---|
| 사용자 메시지마다 (UserPromptSubmit) | 다음 작업에도 중요한 말이 있으면 지시하기 전에 `HUB.md`를 먼저 고치라고 알림. `relay:` 줄이 있는 프로젝트는 오래 쓸 기준·지식은 Relay에 제안하고 현재 상태만 `HUB.md`에 쓰게 함 |
| 지시 전 (PreToolUse, `proj task`·`reply`·`ask`) | 이 채팅에서 `HUB.md`를 아직 안 봤으면 한 번 막고(실행 안 됨을 첫 줄에 알림) 보여 줌. 그 뒤에는 다른 채팅이나 사용자가 바꾼 줄(이 채팅이 Edit·Write나 셸 명령으로 직접 고친 것은 제외) 또는 새로 승인된 Relay 항목이 있을 때만 막고 그것만 보여 줌. 같은 명령을 다시 보내면 통과 |
| 지시 후 (PostToolUse) | 이번 메시지에서 `HUB.md`를 안 고쳤으면 빠진 지침이 없는지 한 번 확인시킴. `relay:` 줄이 있으면 `HUB.md`를 고쳤어도 Relay에 제안할 것이 없는지 확인시킴. 파일이 4 KB를 넘으면 압축시킴 |
| 답을 마칠 때 (Stop) | 사용자 메시지에 오래 쓸 기준 같은 말(`앞으로`, `항상`, `기준`, `금지` 등)이 있었는데 지시도 제안도 없이 끝나면, Relay에 제안할 것인지 한 번 확인시킴. `relay:` 줄이 있는 프로젝트가 하나도 없으면 아무것도 안 함 |
| 새 채팅·재개·컨텍스트 압축 (SessionStart) | 본 기록을 지워 다시 보여 줌 |

지침 중 필요할 때만 쓰는 부분은 `hub/guides/`에 있고, 채팅마다 처음 쓸 때 같은 hook이 보여 준다: `relay.md`는 `relay:` 줄이 있는 프로젝트의 첫 명령, `codex.md`는 첫 `proj ask … codex`·`--codex`. Relay 서버의 사용법(`/api/v1/guide`)은 `.relay-cache/guide`에 사본을 두고 한 시간에 한 번 확인해, 바뀌었을 때만 알린다.

막는 것은 "안 보고 지시하기"뿐이다. 기록은 알림이라 허브가 판단한다. 허브 설정은 시작할 때 읽으므로 바꾸면 `proj hub install`로 재시작한다. `proj rm --purge`는 그 프로젝트의 `HUB.md`도 지운다.

#### Relay 문서

일하는 기준과 지식은 Relay에 두고 `HUB.md`에는 현재 상태, 금지선 몇 줄, 읽을 문서 이름만 남길 수 있다. `HUB.md`에 `relay: <공간>/<문서>` 줄을 문서마다 하나씩 쓴다(한 줄에 쉼표로 여러 개도 가능). 이 줄이 없는 프로젝트는 서버를 부르지 않고 전과 똑같이 동작한다.

첫 `relay:` 줄에는 그 프로젝트 자기 공간의 문서를 쓴다. 다른 공간의 문서(`development/…`)는 그 아래에 쓰고, 허브 hook은 똑같이 다룬다(이름, 승인된 변경, 지시와 맞는 항목). 여러 프로젝트에서 쓸 개발 지식은 `development`에, 프로젝트 이름과 주소, 수치는 그 프로젝트 공간에 둔다.

| 상황 | 동작 |
|---|---|
| 지시 전 | `GET <RELAY_URL>/api/v1/items/<공간>%2F<문서>`의 `sections[]`를 사본으로 받음. 문서마다 3초 제한, 여러 문서는 동시에 |
| 보여 주는 것 | 문서 본문 전체는 안 보여 줌. 문서 이름, 지난번 뒤로 바뀐 항목(`rev` 비교, 한 번), 채팅에서 처음 보여 줄 때만 지시의 단어로 검색(`/search`)한 항목 최대 3개·2,000자(단어 두 개 이상이 맞는 것만). 단어는 지시문에서만 뽑음(`< 파일`로 보내면 그 파일의 앞 20 KB, 옵션과 경로는 제외). `HUB.md`를 빼고 합쳐 3,000자 이내 |
| 5분 안에 받은 사본이 있음 | 서버를 부르지 않고 사본 사용. 승인한 변경은 최대 5분 뒤 반영되고 한 번 다시 보여 줌 |
| 응답 없음·실패(401, 500 등) | 마지막 사본을 쓰고 `OLD COPY`와 받은 시각, 이유를 알림. 검색은 건너뜀. 1~2분 뒤에 다시 시도 |
| 실패했고 사본도 없음 | 못 읽었다고 알리고, 그 이유로는 막지 않음 |
| 문서 없음(404) | 사본을 지우고 없다고 알림 |

설정은 `~/.agent-hub/config`의 `RELAY_URL`(예: `https://relay.example.com`)과 `RELAY_AUTH_FILE`(`Authorization: …` 헤더 한 줄이 든 파일, 권한 600). 기본값은 없고, 바꾸면 재시작 없이 바로 반영된다. 키는 `curl -H @파일`로만 쓰고 출력·로그·명령 인자에 남기지 않는다. 사본은 `~/.agent-hub/hub/.relay-cache/`(지워도 다시 받음). 제안(`POST /changes`)은 허브가 직접 `curl`로 하며, `hub/settings.json`에서 허용하지 않았으므로 매번 승인 창이 뜬다.

프로젝트 에이전트의 Relay 읽기 (`proj relay <name> on`):

| 항목 | 내용 |
|---|---|
| 쓰는 법 | `relay search <단어>`로 찾고 `relay <공간>/<문서>#<항목>`으로 하나만 연다. 검색 공간은 `HUB.md`의 첫 `relay:` 줄이 가리키는 공간과, Relay에서 그 공간이 함께 쓰도록 설정한 공간(`relay:` 줄이 없으면 키로 읽을 수 있는 모든 공간). `relay <공간>/<문서>`는 문서 전체, 인자 없이 쓰면 서버 안내, `relay /api/v1/… [이름=값]`은 원본 응답. GET만 하고, 쓰기는 서버가 키로 거부 |
| 한글 문구 | 쓰기 전에 `relay common/writing`(문서 전체)을 읽으라고 작업 지시문에 항상 넣음(Claude·Codex 작업). 키가 `common` 공간을 읽을 수 있어야 함 |
| 키 | `~/.agent-hub/projects/<name>.relay.token`(0600) → secret `/run/secrets/relay_token`. 도구 출력과 로그에서 가려짐. 허브 키는 거부. 어느 공간을 읽을지는 Relay에서 키마다 정함 |
| Codex | `proj task --codex`, `proj ask`, `ask-codex`(`--image` 제외)에는 MCP 서버 `relay`(`<RELAY_URL>/mcp`)도 등록. 읽기 도구 7개만 켬. 계정 Relay 키가 있는 Codex 작업은 그 키로 결과도 올림(`proj helper relay`). 자세히는 [cli-auth-setup.md](cli-auth-setup.md) "Relay MCP" |
| 제안 | 에이전트는 못 함. 문서가 틀렸거나 없어서 일이 크게 막혔을 때만 보고에 한 줄, 제안할지는 허브가 판단 |
| 키 교체 | 새 키로 다시 `on` |

계정 전환 (한도에 걸렸을 때):

| 순서 | 명령 | 비고 |
|---|---|---|
| 1 | `proj hub login --account fins` | 계정마다 처음 한 번, 맥미니 화면에서. 브라우저 로그인 → 폴더 신뢰 `y` → `/exit` |
| 2 | `proj hub run --account fins` | 처음 한 번. "Enable Remote Control?" `y` → 연결되면 Ctrl+C |
| 3 | `proj hub use fins` | `HUB_ACCOUNT` 변경 후 서비스 재시작. 그 계정의 Claude 앱에서 `hub` 사용. 로그인 안 된 계정이면 거부 |

채팅 기록은 계정별로 따로 남고 옮기지 않는다. 새 계정의 hub는 `proj status`·작업 기록으로 이어 간다. `proj hub status`는 현재 계정과 사용량도 보여 준다.

## 이미지 생성

Codex CLI로 만든다(GPT 이미지). 로그인된 Codex 계정이 있어야 한다(`proj helper ls`).

| 쓰는 곳 | 명령 |
|---|---|
| 허브 | `proj ask <name> codex --image <file.png> [--ref <path>]… <설명>` → ask 폴더 |
| 프로젝트 에이전트 | `ask-codex --image <out.png> [--ref <img>]… <설명>` → 그 경로 (편집·참조 이미지는 `--ref`) |

자세히: [cli-auth-setup.md](cli-auth-setup.md) "래퍼".

## 이미지

| 이미지 | 내용 | 자동 선택 |
|---|---|---|
| `agent-hub:base` | Claude Code, gh, git, Node, Docker CLI | 아래에 해당 없음, 마케팅 프로필 |
| `agent-hub:web` | base + Playwright MCP, Chromium, 한글 글꼴 | `package.json` |
| `agent-hub:rust` | base + Rust(rustfmt, clippy, rust-analyzer), `sqlx-cli`(PostgreSQL) | `Cargo.toml` |
| `agent-hub:rust-web` | rust + web | 둘 다 |

- 판단: 프로젝트 폴더와 한 단계 아래(워크스페이스의 저장소). `proj add`는 넓히기만 하고 줄이지 않음. 직접 지정한 다른 이미지는 건드리지 않음.
- rust-analyzer: rust 계열 이미지에서 Claude Code LSP 플러그인 `rust-analyzer-lsp@claude-plugins-official`을 켬(정의·참조 찾기). 호스트에 마켓플레이스가 있어야 함: `proj plugin source add anthropics/claude-plugins-official` 후 `proj image <name> <같은 이미지>`(또는 `proj new`·`add`가 자동).
- MCP: web 계열에만 `playwright`(`image/mcp.json` → `/etc/agent-hub/mcp.json`).
- 바꾼 뒤(#29 이전 프로젝트): `proj build`가 코드에 맞지 않는 프로젝트를 알려 줌 → `proj image <name> <image>`. 예전 base에는 Playwright가 있었으므로 프론트 프로젝트는 `web`으로 옮겨야 함.

## 브라우저 (Playwright)

| 항목 | 내용 |
|---|---|
| 이미지 | `agent-hub:web`, `agent-hub:rust-web`만 (위 "이미지") |
| 에이전트 | `playwright` MCP(`@playwright/mcp`, `/etc/agent-hub/mcp.json`): headless Chromium, 세션마다 새 프로필(`--isolated`). 스냅샷·스크린샷은 `/tmp/playwright-mcp`(저장소에 남기려면 파일명에 프로젝트 안 절대 경로). 컨테이너 안 개발 서버(`localhost:<port>`)를 열고 클릭·입력·스냅샷·스크린샷 |
| 저장소 테스트 | `npx playwright test`. 시스템 라이브러리는 이미지에 있음. 그 Playwright 버전의 브라우저가 아직 없으면(`Executable doesn't exist`) `npx playwright install chromium`(node 권한). 버전마다 맥미니에서 한 번이면 됨 |
| 브라우저 위치 | 저장소용: `PLAYWRIGHT_BROWSERS_PATH=/var/agent-hub/browsers`, 모든 프로젝트가 함께 쓰는 볼륨 `agent-hub-browsers`. 컨테이너를 다시 만들거나 이미지를 다시 빌드해도 남음. MCP용: 이미지 안 `/ms-playwright`(`mcp.json`의 `env`). 서로 영향 없음 |
| 옛 브라우저 정리 | `proj idle`이 하루 한 번, 실행 중 작업이 없을 때 `BROWSER_DAYS`(기본 30)일 동안 읽지 않은 버전을 지움(기록은 `idle.log`). 필요하면 다시 받으면 됨. Playwright의 자체 정리는 끔(`PLAYWRIGHT_SKIP_BROWSER_GC=1`): 다른 프로젝트의 경로가 안 보여 그 브라우저까지 지움. `npx playwright uninstall --all`은 모두의 것을 지우므로 쓰지 않음 |
| 브라우저 종류 | Chromium만. Google Chrome은 linux arm64 빌드가 없음 |
| 글꼴 | `fonts-noto-cjk`(한글). 없으면 스크린샷의 한글이 네모로 나옴 |
| 외부 사이트 | 페이지 읽기는 WebFetch·WebSearch가 먼저. headless Chromium은 봇으로 판별되기 쉬움(`navigator.webdriver`, `HeadlessChrome` UA, 반복 접속). 차단·CAPTCHA가 나오면 우회하지 않고 멈춰서 보고 |
| 적용 | `proj build` 후 `proj up <name>` |

## 빌드·테스트 순서 (`heavy`)

여러 작업이 빌드와 테스트를 겹쳐 돌리면 메모리가 모자라 실패하고 다시 시도한다. 그래서 모든 프로젝트 컨테이너가 맥미니 전체에서 정해진 수(기본 2개)만 동시에 돌린다. 코드 작성은 겹쳐도 되고, 무거운 명령만 기다린다.

| 항목 | 내용 |
|---|---|
| 전체 차례 | `cargo build`·`test`·`clippy`·`sqlx prepare`, `pnpm test`·`build`·`e2e`, vitest·playwright 전체 실행 |
| 좁은 차례 (따로 셈) | `cargo check`, `-p <crate>`를 준 cargo 명령, 파일을 지정한 테스트, `vitest related`. 긴 전체 검사를 기다리지 않음 |
| 가벼운 차례 (따로 셈, 동시 실행은 `HEAVY_SLOTS`의 2배) | `heavy --light <명령>`: 이미 빌드된 도구의 짧은 실행. 그 안에서 `cargo`·`pnpm`으로 시작한 빌드는 자기 차례를 따로 기다림. `heavy cargo run …`은 새로 컴파일할 것이 없으면 자동으로 여기로 보내고, 있으면 전체 차례 |
| 한 번만 기다림 | `scripts/verify.sh`: 스크립트 안에 `heavy`가 있으면(harness 0.21.1 이후 템플릿) 그대로 실행. 이미 통과한 코드는 기다리지 않고, 검사할 때만 차례를 한 번 받아 끝까지 씀. 없으면 `heavy scripts/verify.sh`: 받은 차례를 끝까지 쓰고 안의 단계는 다시 기다리지 않음 |
| 기다리지 않음 | `heavy` 없이 쓴 `cargo run`·`fmt`, `pnpm install`·`dev`·`lint`·`typecheck`, rust-analyzer |
| 동작 | `cargo`·`pnpm`은 PATH 앞의 shim이 자동으로 줄 세움. 그 밖(이미지 빌드, 다른 컨테이너 안의 테스트)은 에이전트가 `heavy <명령>`. 기다릴 때 앞의 수와 예상 시간(최근 20번 평균)을 출력하고, 차례가 오면 바로 실행 |
| 안전장치 | 45분을 기다리면 그냥 실행. 명령이 죽으면 차례를 돌려줌. 큐를 쓸 수 없으면 그냥 실행 |
| 동시 실행 수 | `HEAVY_SLOTS`(기본 2, 차례마다. `0`이면 끔). 다음 작업 실행부터 적용. `heavy.log`에 종료 코드 137이 보이면 메모리가 모자란 것이니 `1`로 낮춤 |
| 기록 | `~/.agent-hub/tasks/<name>/heavy.log`: 시각, 차례, 대기 초(`wait`), 실행 초(`run`), 종료 코드(137이면 메모리 부족일 수 있음), 작업 id(`task`, 작업 밖이면 `-`), 명령 전체. 비밀값일 수 있는 인자(변수·헤더·토큰 같은 이름의 옵션 값, URL, 긴 무작위 문자열, 공백이 든 인자)는 `***`. 5 MB를 넘으면 `heavy.log.1`로 바뀜 |

- 기간별 비교(대기·실행 시간, 메모리 부족으로 꺼진 수). 날짜 둘은 시작과 끝, 끝 날짜 포함:

```bash
awk -v a=2026-12-27 -v b=2026-12-28 '$1>=a && $1<=b { split($4,w,"="); split($5,r,"="); n[$3]++; W[$3]+=w[2]; R[$3]+=r[2]; if ($6=="exit=137") k[$3]++; if (r[2]<15) { s[$3]++; S[$3]+=w[2] } } END { for (l in n) printf "%-7s %5d개 대기 %.1fh 실행 %.1fh 137 %d개 | 15초 미만 %d개 대기 %.1fh\n", l, n[l], W[l]/3600, R[l]/3600, k[l], s[l], S[l]/3600 }' ~/.agent-hub/tasks/<name>/heavy.log
```

- 에이전트의 Bash 제한 시간은 기본 10분, 최대 60분(`image/agent-run`). 기다리다 끊겨 다시 시도하지 않게.
- 프로젝트가 자체 빌드 대기열을 갖고 있으면 빼야 한다. 두 대기열이 서로를 기다릴 수 있다.
- pnpm 저장소(`.pnpm-store`, 프로젝트 폴더 바로 아래)는 지우지 않고 그 프로젝트의 작업들이 함께 쓴다. git에는 보이지 않게 `.git/info/exclude`에 넣는다. pnpm이 이미지에 없으면 corepack으로 `packageManager` 버전을 받는다.
- 적용: `proj build` 후 프로젝트마다 `proj up <name>`. 옛 이미지의 컨테이너는 줄을 서지 않는다.

## Docker (프로젝트 컨테이너 안)

| 항목 | 내용 |
|---|---|
| 접속 | `docker`, `docker compose`가 `DOCKER_HOST=tcp://docker:2375`(그 프로젝트의 프록시)로 호스트 Docker를 씀. 컨테이너에 소켓은 없음 |
| 할 수 있는 것 | 자기 프로젝트 컨테이너·볼륨·네트워크 생성·조작, 프로젝트 폴더 안 bind mount(`-v $PWD:/app`), 포트 게시, 이미지 pull·build |
| 막힌 것 | 프로젝트 폴더 밖 마운트, `--privileged`·`--cap-add`·장치, host PID/IPC/네트워크, 다른 프로젝트 것, 남의 이미지 삭제·prune, 비밀 이름·토큰 값의 build arg. 자기가 빌드한 이미지는 `docker rmi` 가능. 규칙: [architecture.md](architecture.md) "Docker 프록시 규칙" |
| 게시한 포트 | 에이전트에서는 `host.docker.internal:<포트>`로 접속 (`localhost` 아님). 맥미니에서는 `localhost:<포트>` |
| 빌드 | 클래식 빌더 (`DOCKER_BUILDKIT=0`). BuildKit 전용 문법(`RUN --mount` 등)은 안 됨. 비공개 의존(토큰 필요) Dockerfile은 로컬에서 빌드하지 않음: CI release가 빌드, 에이전트는 "미검증"으로 보고 |
| Testcontainers | `TESTCONTAINERS_HOST_OVERRIDE=host.docker.internal`, Ryuk 끔(소켓 마운트가 필요해서). 남은 컨테이너는 `proj down`·`rm`이 라벨로 정리 |
| 준비 | 이 기능 이전에 만든 프로젝트는 `proj build` 후 `proj up <name>` (프록시 서비스 추가) |

## 참고 저장소 (`proj ref`)

작업하지 않고 코드 검토·찾기에만 쓰는 저장소. 작업은 그 저장소의 프로젝트에서 따로 한다.

| 항목 | 내용 |
|---|---|
| clone | `$WORKSPACE_ROOT/refs/<repo>` — 프로젝트 checkout과 따로 둔 전용 clone, 기본 브랜치에 둠. `owner/repo`는 호스트 `gh`, URL은 `git clone`. 같은 이름의 다른 저장소면 거부 |
| 마운트 | 연결한 프로젝트 컨테이너에만 `/refs/<repo>` 읽기 전용(쓰기는 `Read-only file system`). 목록은 `~/.agent-hub/projects/<name>.env`의 `REFS`, compose 추가 파일 `<name>.refs.yml`은 `proj`가 매번 만듦. 다른 프로젝트에는 안 보임 |
| 갱신 | `proj task`·`proj reply`가 작업을 띄우기 직전에 호스트에서 `git pull --ff-only`. 실패(원격 막힘, 잠금)하면 경고만 하고 작업은 진행. 수동은 `proj ref update [repo]` |
| 인증 | 호스트의 clone·pull(참고 저장소, 플러그인 소스, `--repo` URL)은 github.com https에 호스트 `gh` 로그인을 인증 도우미로 붙여 실행(`gh auth setup-git` 없이도 비공개 저장소 pull 가능) |
| 안내 | 작업 지시문에는 넣지 않음. 워크스페이스 CLAUDE.md의 "참고 저장소" 절에 적음(`harness:workspace-claude-md`). `proj ref add`가 넣을 한 줄을 출력 |
| 이름 | 프로젝트 이름 `refs`는 쓸 수 없음(같은 폴더) |
| clone 삭제 | 자동으로 지우지 않음. `proj ref ls`에서 쓰는 프로젝트가 없으면 폴더를 지움 |

## 플러그인

| 항목 | 내용 |
|---|---|
| 소스 | `proj plugin source add DietrichGebert/ponytail` → `~/.agent-hub/plugins/ponytail/` (`owner/repo`는 호스트 `gh`, URL은 `git clone`). 모든 컨테이너에 `/opt/plugins`로 읽기 전용 마운트 |
| 켜기 | `proj plugin app add ponytail@ponytail --env PONYTAIL_DEFAULT_MODE=full`. 이름은 `<플러그인>@<marketplace.json의 name>`. harness는 `harness@devsosin-harness`(기본 켬, 아래 "harness") |
| 설정 파일 | `~/.agent-hub/projects/<name>.managed-settings.json` (jq로 생성: `env`, 원격 소스만 `extraKnownMarketplaces`·`enabledPlugins`) → `/etc/claude-code/managed-settings.json:ro`. 없으면 `proj new`·`up`·다음 작업에서 `image/managed-settings.json` 기본값으로 만듦 |
| 로드 | `source`가 폴더 경로(`./plugins/x`, `metadata.pluginRoot` 기준 이름)인 플러그인은 `env.AGENT_HUB_PLUGINS`(공백 구분)에 넣고, `agent-run`이 매 실행 `--plugin-dir /opt/plugins/<market>/<경로>`로 checkout에서 바로 로드(init 이벤트에 `<플러그인>@inline`, 플러그인 캐시 안 씀). hook·LSP(rust-analyzer-lsp)·skill·`env` 옵션 그대로 동작(컨테이너 확인). 경로 계산은 `image/plugin-dirs`(호스트 `bin/proj`도 같은 스크립트 사용). 확인: `proj plugin <name> ls`의 `loads:` 줄. `nothing: this image cannot load…`이면 이미지가 이 기능 이전 것 → `proj build`, `proj up <name>` |
| 원격 소스 | `source`가 객체(`git-subdir`·`url`·`github`)이거나, `strict: false`인데 폴더에 `.claude-plugin/plugin.json`이 없는 항목은 예전처럼 managed 플러그인(`enabledPlugins` + `/opt/plugins/<market>` 디렉터리 마켓플레이스). 처음 쓸 때 `CLAUDE_CODE_SYNC_PLUGIN_INSTALL=1`로 Claude 설정 볼륨에 설치, 신뢰 확인 없음 |
| 반영 | 다음 `claude -p` 작업부터, 컨테이너 재시작 없음 (파일을 같은 inode에 덮어써 실행 중 컨테이너에도 바로 보임. OrbStack에서 확인) |
| 갱신 | `proj plugin source update [marketplace]` → 다음 작업부터 새 코드. 컨테이너는 플러그인 코드를 바꿀 수 없음 |
| 이미지 반영 | `proj build` 후 `proj up <name>` |
| harness | 캐시 대신 매 실행 `agent-run --plugin-dir /opt/harness/plugins`로 checkout에서 직접 로드. `proj task`·`reply`가 시작 직전에 호스트 `HARNESS_DIR`을 `git pull --ff-only`(5분 안에 받은 적 있으면 건너뜀, 실패하면 경고만), 작업 `meta`에 `HARNESS=<커밋>`, 바뀌었으면 `harness <이전> → <이후>` 출력. 끄기는 `proj plugin <name> rm harness@devsosin-harness`(managed settings `env.AGENT_HUB_HARNESS=0`). `proj shell`에서 직접 `claude`를 실행하면 harness가 없음 → `agent-run` 사용. 실행 중인 다른 작업도 pull 뒤의 skill 파일을 읽을 수 있음(작업 시작 때만 pull) |
| 준비 | 이 기능 이전에 만든 프로젝트는 `proj up <name>` 한 번 (새 마운트 추가) |

- skill 호출(headless 작업): 지시문에 플러그인 접두를 붙인 이름으로 "Skill 도구로 `ponytail:ponytail-review`를 실행하라"처럼 쓴다(`harness:implement` 등). 접두 없는 `/ponytail-review`는 지침만 읽고 따라 하는 데 그칠 수 있다. 접두 이름으로 부르면 SKILL.md가 주입되고 transcript에 `Launching skill`이 남음(2026-11-28 확인).
- ponytail 지도(SessionStart): 저장소의 최상위 공개 이름을 폴더별로 모아 2000자(`PONYTAIL_MAP_CHARS`) 안에서 넣는다. Rust는 줄 맨 앞 `pub fn|struct|enum|trait|type`만 잡고 `const`·`static`·`pub(crate)`·macro는 빠진다. 지도 길이는 늘리지 않는다(결정). 흩어진 상수 찾기는 clippy·rust-analyzer·grep으로.

## 권한·훅 프로필

프로젝트 managed settings(`~/.agent-hub/projects/<name>.managed-settings.json`, 읽기 전용 마운트)에 `image/settings/common.json` + 팀 프로필을 합쳐 넣는다. deny 목록과 훅은 이어 붙이고, 플러그인·`env`는 그대로 둔다. `proj up`·작업 시작 때 저장소 파일로 다시 맞추므로 `git pull`만으로 반영된다.

| 프로필 | 내용 |
|---|---|
| 공통 | `.env` 계열·`*.pem`·`*.key` Read/Edit deny, `sudo` deny. 가드 훅, 작업 기록 훅, 세션 시작 때 최근 기록 |
| `dev` (기본) | 추가 deny 없음: issue, 브랜치 push, `gh pr create` 가능. 병합은 `--merge` 작업에서만. Rust 검사 훅(`rust-check`) |
| `marketing` | `git push`, `git remote add/set-url`, 데이터를 바꾸는 `curl`(`-X POST` 등, `-d`, `-F`)·`wget` deny |

| 훅 (`image/hooks/`, 이미지 `/usr/local/lib/agent-hub/hooks/`) | 동작 |
|---|---|
| `guard` (PreToolUse) | ① 경로·명령에 `.env` 이름이 있으면 거부, `.env.example`만 허용 ①-2 Codex 로그인 폴더(`/var/agent-hub/codex`, `$CODEX_HOME`) 접근 거부 ② 파일 도구(Write·Edit) 쓰기는 프로젝트 폴더, `/tmp`, Claude 프로젝트 메모리만 ③ `.claude/settings.json`·`settings.local.json` 쓰기 거부(파일 도구와 셸 쓰기 모두) ④ `git commit` 전 커밋될 내용에서 토큰(`sk-ant-`, `ghp_`, `github_pat_`, AWS·Slack·Google 키)·개인키 블록을 찾으면 거부(값은 안 보여 줌) ④-2 `docker build`·`compose build`: 비밀 이름의 `--build-arg`, Dockerfile의 비밀 이름 `ENV`에 변수 대입·`.netrc`·`.git-credentials`·`*.token`·`/run/secrets` `COPY`/`ADD`·토큰 값이 있으면 거부(줄 번호만 보여 줌) ⑤ `gh pr merge`, `pulls/<n>/merge` API, 기본 브랜치(main·origin HEAD)에서의 commit·`git merge`(원격 없는 저장소의 병합 경로), 그쪽으로의 push·`--all`은 `AGENT_HUB_ALLOW_MERGE=1`(`proj task --merge`)일 때만 ⑧ conflict marker(`<<<<<<<`·`>>>>>>>`)가 남은 채로 `git commit`·`--continue` 거부 |
| `guard` → `secrets check` | 환경변수 전체나 토큰을 출력하는 명령 거부(Bash·Monitor, Codex는 `cli-guard` 경유). 아래 "비밀값 가리기" |
| `secrets redact` (PostToolUse, 모든 도구) | 도구 출력의 비밀값을 모델이 보기 전에 `[REDACTED]`로 바꿈. 바꿀 것이 없으면 아무것도 반환하지 않음 |
| `pr-check` (dev) 동작 조건 | 지시문에 issue(`#N`, `owner/repo#N`, issue URL)가 있는 작업만. `proj`가 `prompts.log`에서 찾아 `AGENT_HUB_TASK_ISSUES`로 넘기고, 훅이 `gh`로 확인해 PR 번호는 뺀다. `PR #N`이라고 쓴 번호는 처음부터 세지 않고, merge 작업의 `#N`은 앞에 `issue`·`이슈`가 있을 때만 issue로 본다. issue 없는 작업과 `proj shell`에서는 PR을 막지 않고 종료도 붙잡지 않음 |
| `pr-check pre` (PreToolUse) | `gh pr create` 본문에 `Closes\|Fixes\|Resolves\|Refs [owner/repo]#N` 또는 `No issue: <이유>` 줄이 없으면 거부. 본문은 `--body`, `--body-file`/`-F`, heredoc, 같은 명령에서 만든 파일·변수에서 읽음. 읽을 수 없으면(`--fill`, `--web` 등) 거부하고 `--body-file`을 요구. release PR(`develop` → `deploy`)은 통과. `gh pr merge`는 PR이 conflict marker를 추가하면 거부(issue 없는 작업도) |
| `pr-check stop` (Stop) | 작업이 추적 파일을 바꿨는데(시작 커밋 `AGENT_HUB_TASK_SHA`와 비교, 커밋 전후 모두) 받은 issue가 이번 실행 뒤로 한 번도 갱신되지 않았으면 종료를 한 번 막고 체크박스·남은 일을 적게 함. 브랜치 없는 작업(워크스페이스 루트)은 비교할 수 없어 바꾼 것으로 봄. merge 작업은 막지 않음 |
| `pr-check post` (PostToolUse) | PR이 issue를 링크한 경우. PR 생성 뒤: 연결된 issue에 안 끝난 체크박스가 있으면 알림. `gh pr merge` 뒤: 아직 열린 `Closes` issue(다른 저장소 포함), 체크박스가 남은 채 닫힌 issue, 상위 epic 목록 갱신을 알림. 막지 않고, issue 번호와 개수만 보여 줌. `gh`·네트워크·`jq` 실패는 조용히 통과. 토큰이 못 보는 저장소의 issue는 알리지 못함 |
| `worklog` (Stop) | 추적 파일이 시작 커밋과 다른데(`log/YYYY-MM.md` 제외) 작업 브랜치가 적힌 행이 없으면 한 번 막고 표에 한 행을 요청 (아래 "작업 기록"). 막지 않는 것: merge 작업, 브랜치 없는 작업(워크스페이스 루트), `proj shell`, `marketing`(행에 브랜치 열이 없음) |
| `worklog recent` (SessionStart) | 표 머리글, 행 형식, 작업과 함께 커밋하라는 안내와 가장 최근 `log/YYYY-MM.md`의 마지막 5행을 맥락으로 넣음. 기록이 없어도 안내는 넣음 |
| `rust-check edit` (PostToolUse, dev) | Edit·Write·MultiEdit로 `.rs`에 쓴 새 텍스트에서 SQL 상태 문자열(`status = 'PENDING'`, `IN ('PAID', …)` 등)을 찾으면 바로 알림(enum + 바인딩 파라미터로). 기존 코드는 보지 않음 |
| `rust-check stop` (Stop, dev) | 브랜치가 기본 브랜치보다 `.rs`를 바꿨으면(커밋 전후 모두, 파일 시각이 아니라 git 비교) `cargo fmt --check`와 바뀐 crate만 `cargo clippy -p <crate> --all-targets -- -D warnings`. 통과한 코드는 다시 검사하지 않음(`.git/agent-hub-rust-check`). 바뀐 crate를 쓰는 다른 crate와 테스트는 PR 전 전체 verify(harness `github-pr`)가 봄. 실패하면 한 번 막고 고치게 함(변경 전부터 있던 실패는 보고만). `Cargo.toml` 없는 저장소·git이 아닌 폴더·cargo 없는 이미지는 통과, 워크스페이스 루트면 한 단계 아래 저장소. `.sqlx`가 있고 `DATABASE_URL`이 없으면 `SQLX_OFFLINE=true`. 제한 시간 1800초(차례 대기 포함). merge 작업은 통째로 건너뜀 |

- 작업은 `bypassPermissions`로 돌므로 allow·ask 규칙은 효과가 없다. 막는 것은 deny와 훅뿐.
- 훅은 문자열 검사라 셸로 우회할 수 있다. 병합을 확실히 막으려면 GitHub 저장소에서 main 브랜치 보호를 켠다. 폴더 경계(②)도 파일 도구만 막는다.
- 훅이 쓰는 값은 managed settings `env`에 `bin/proj`가 넣는다: `AGENT_HUB_PROFILE`(기록 열), `AGENT_HUB_PROJECT_DIR`(폴더 경계, 워크스페이스 판단). `proj shell` 세션에도 적용된다.
- 반영하지 않은 것: `rm -rf` 공통 deny(개발 작업이 자주 씀, git으로 복구), 게시·광고 API 호스트 차단(문자열 검사는 우회됨. 컨테이너에 게시 토큰을 주지 않는 것과 네트워크 송신 제한으로 다룸).
- 저장소 고유 규칙(예: 마케팅 SSOT 보호, 린트 훅)은 그 저장소의 `.claude/settings.json`에 커밋한다. managed 규칙이 우선하고, 에이전트가 고칠 수 있는 파일이라 공통 규칙은 넣지 않는다.
- 적용: `proj build` 후 프로젝트마다 `proj up <name>`(새 이미지로 컨테이너를 다시 만듦. 훅 스크립트와 시간대가 이미지에 있음). 기존 프로젝트는 `dev`, 마케팅 프로젝트는 `proj profile <name> marketing`.
- 컨테이너 시간대는 KST(`TZ=Asia/Seoul`, 이미지). 작업 기록·커밋 시각 모두.

### 비밀값 가리기 (`image/hooks/secrets`)

거부는 보조이고(셸은 다른 방법으로 환경을 읽을 수 있음), 출력에서 가리는 것이 본 방어다.

| 항목 | 내용 |
|---|---|
| 거부 | `env`·`printenv`·`export`·`declare -p`·`set`(인자 없이), `/proc/<pid>/environ`, `gh auth token`, `gh auth status --show-token`, `git credential fill`, 이름에 `TOKEN`·`SECRET`·`PASSWORD`·`API_KEY`·`CREDENTIAL`이 있는 변수의 `printenv`·`echo`·`cat <<<` 등, `cat /run/secrets/…`. 파이프·`;`·`$(…)`·`bash -c` 안도 봄. 따옴표 안의 글(커밋 메시지, PR 본문)은 명령으로 보지 않음 |
| 허용 | `env FOO=1 cmd`, `set -e`, `export A=1`, `printenv AGENT_HUB_PROFILE`, `gh auth status`, `[ -n "$GH_TOKEN" ] && echo set`, `cmd <<<"$GH_TOKEN"`(출력하지 않는 명령에 넘기기) |
| 가리는 값 | 위 이름의 환경변수 값, `/run/secrets/*`, managed settings `env`의 값(12자 이상, 정확히 일치)과 형식 `gh?_…`, `github_pat_…`, `sk-…`, `AKIA…` |
| 훅이 실패하면 | 스크립트 안의 오류: 출력 대신 `output withheld`(값·예외 내용은 안 씀). 훅이 아예 못 돌면(시간 초과 20초, 강제 종료, 옛 이미지에 파일 없음) Claude Code가 **원래 출력을 그대로** 모델에 줌. `onFailure: "block"`도 이를 막지 못함(2.1.357에서 확인). `check`가 실패하면 명령은 통과 |

| 어디에 | 성공한 명령 | 실패한 명령(exit ≠ 0) |
|---|---|---|
| 모델, 메인 에이전트 | 가림 | 가림(managed 훅만 실패한 호출도 받음) |
| 모델, 서브에이전트 | 가림 | **못 가림**: 훅이 호출되지 않음 |
| `log.jsonl` | 가림 | 가림: `proj`가 파일에 쓰기 전에 `secrets stream`으로 거름(Codex 작업도) |
| `transcript.md` | 가림 | 가림: 만들 때 GitHub·작업 계정·프로젝트의 비밀값과 형식으로 다시 거름 |
| 세션 파일(`~/.agent-hub/sessions/`) | 가림(30,000자 넘는 출력의 `tool-results/` 파일 포함) | 서브에이전트 것은 원문이 남음 |

- 못 막는 것: base64·URL 인코딩·일부만 자른 값, 12자 미만, 명령 안에서 새로 만든 비밀(훅이 값을 모름, 형식이 맞으면 가림), Monitor 이벤트로 온 출력(모델과 세션 파일. `log.jsonl`·`transcript.md`는 가림), 모델이 파일에 쓰거나 네트워크로 보낸 값, `stderr.log`, `CODEX_HOME/sessions`의 Codex 스레드 기록.
- 비밀이 든 파일을 읽으면 모델은 `[REDACTED]`를 본다. 그 파일을 통째로 다시 쓰면 값이 `[REDACTED]`로 바뀌므로 Edit로 고친다.
- 이 기능 이전의 로그는 바뀌지 않는다.

### 작업 기록 (`log/YYYY-MM.md`)

도구 사용 내역이 아니라 사람이 읽는 작업 내역. 에이전트가 작업마다 Markdown 표에 한 행을 쓰고(형식은 세션 시작 때 받음), 파일이 없으면 머리글부터 만든다. 작업내용은 한국어 한 줄.

| 프로필 | 열 |
|---|---|
| `dev` | `일시 \| 이슈·PR \| 작업내용 \| 브랜치` |
| `marketing` | `시각 \| 에이전트 \| 내용 \| 참조` (참조: 항목 ID·주요 파일) |

- 워크스페이스(프로젝트 루트가 git 저장소가 아님): 루트에 기록 하나, 첫 열 뒤에 `대상`(저장소 폴더) 열이 붙는다.
- 단일 저장소: 저장소 루트(`--worktree` 작업은 그 worktree, 브랜치와 함께 커밋).
- 예 (마케팅): `| 2026-11-25 02:46 | cmo | ceo 신규 C-140~C-144, C-131 갱신. 사실·주장·결정 반영은 쓰기 승인 대기라 대기 파일에 정리 | ceo/items, memory/pending-ssot-edits.md |`
- 저장소에 이 기록을 검사하는 스크립트가 있으면 이 형식에 맞춘다. 저장소 자체의 같은 Stop 훅·SessionStart 최근 로그 훅은 빼서 두 번 뜨지 않게 한다.
- 저장소 `.claude/settings.json`의 `ask` 규칙은 작업(`claude -p`, 승인 창 없음)에서 거부와 같다. 에이전트가 고쳐야 하는 경로는 `allow`, 사람만 고칠 것(`.claude/settings.json`, 훅 파일)만 `ask`로 둔다. `allow` 규칙은 작업이 `bypassPermissions`라 없어도 된다.

## 상태

| 상태 | 뜻 |
|---|---|
| `running` | 컨테이너 안에서 실행 중 |
| `done` | 정상 종료 |
| `paused` | context 한도 안내(기본 180k, 200k)를 받고 남은 일을 계획에 적은 뒤 멈춤. `proj status <id>`가 남은 일과 이어 갈 `--from` 명령을 보여 줌 (아래 "context 한도") |
| `failed` | 오류 종료. `proj status <id>`의 결과와 stderr 확인 (`Not logged in`이면 토큰 문제) |
| `lost` | 종료 기록 없이 끝남 (컨테이너 재시작 등). `proj reply`로 이어서 실행 |

## context 한도

긴 세션은 호출마다 전체 context를 다시 보내서 비용이 가장 크다. 훅 `context-stop`(PostToolUse, 공통 프로필)이 `TASK_CONTEXT_MAX`(기본 200k)의 90%와 100%에 한 번씩, 하던 부분만 끝내 커밋하고 남은 일을 `docs/plans/<topic>.md`에 적은 뒤 멈추라고 알린다. 알리기만 하고 세션을 강제로 끊지는 않는다.

| 항목 | 내용 |
|---|---|
| 크기 | 훅 입력에는 창 크기만 있어서 대화 기록(`transcript_path`) 끝의 마지막 응답 `usage`로 계산 (`proj status`와 같음). 한 호출 늦을 수 있음 |
| 검사·PR 단계 | 변경을 다 마쳤고 검사, 그에 따른 수정, push, PR만 남았으면 그 단계를 끝내고 멈추게 함 |
| 이어받기 | 계획에 `Read next` 목록(파일, 줄 범위, 함수, 이유. 10줄까지)을 적게 하고, `--from` 작업은 그 줄부터 읽음. 실측: 이어받은 세션이 첫 수정 전에 context 89k(시작 약 34k)를 씀 |
| 한 번에 늘어나는 양 | 도구 출력 하나를 제한 (`agent-run`): Bash 1만 자(넘으면 파일로 저장하고 2 KB 미리보기), Read 약 2만 자(`CLAUDE_CODE_FILE_READ_MAX_OUTPUT_TOKENS=5000`). 250개 작업 실측: 2~3만 자 출력 여러 개를 한 단계에 나란히 실행해 최대 114k 토큰이 늘었음. 출력이 여러 개면 여전히 한도를 넘어설 수 있음 |
| 알리지 않는 때 | subagent, `--merge` 작업, merge·rebase 도중(끝난 뒤 첫 호출에서 알림), `proj shell`, Codex 작업 |
| 기록 | `tasks/<name>/<id>/context`에 `<단계> <토큰>`. 실행마다 새로 시작 |
| push | 멈춘 뒤 `pause-push`가 추적 중인 파일의 남은 변경을 `wip:` 커밋으로 묶고 작업 브랜치를 push (guard 검사 그대로, force 없음, 기본 브랜치 제외). git에 넣지 않은 새 파일은 커밋하지 않고 개수만 알림. 결과는 `proj status <id>`의 `pushed` 줄. `Left: nothing`이면 하지 않음 |
| 이슈 | 남은 일이 있는 채 멈출 때는 `pr-check stop`이 이슈 갱신을 요구하지 않음 (상태는 계획 파일에). `Left: nothing`이면 평소대로 요구 |
| 보고 | 마지막 줄 `Left: <계획>, <다음 단계>` 또는 `Left: nothing`. 남은 일이 있거나 줄이 없으면 `paused` |

## 계정별 자리와 대기열

허브 채팅끼리는 서로 모르므로 `proj`가 모든 프로젝트와 채팅을 합쳐 센다 (`lib/slots.sh`).

| 항목 | 내용 |
|---|---|
| 크기 | `--size small\|large`. 기본은 `opus`면 `large`, 아니면 `small`. `reply`는 작업의 크기를 유지 |
| 큰 작업 | 계정마다 동시에 `LARGE_SLOTS`개 |
| 한도 | 현재 사용률 + 실행 중 작업이 더 쓸 양 + 새 작업의 예상량이 `USAGE_PLAN_MAX`를 넘으면 거부 (5시간, 7일 각각). 계정별 값이나 `--over-limit`(작업 하나, 사용자가 요청할 때만)로 98%까지. 90%를 넘는 구간에서는 예상량을 중앙값이 아니라 상위 10% 값으로 셈하고, 기록이 5개가 안 되면 올리지 않음. 예상이라 실제 사용이 더 클 수 있음 |
| 예상량 | 같은 크기의 끝난 작업 최근 30개의 중앙값. 그 계정에서 혼자 돈 작업만 세고, 5개가 안 되면 모든 계정에서, 그래도 모자라면 0. `~/.agent-hub/usage/history.tsv`에 작업마다 한 번 기록 |
| 예외 | 실행 중 작업이 없고 사용률이 20% 미만인 계정은 예상량과 상관없이 시작 (기다려도 자리가 더 나지 않음) |
| 동시 시작 | 잠금 하나 아래에서 확인하고 자리를 잡으므로 두 채팅이 같은 자리를 얻지 못함 |
| 계정 고르기 | `--account`가 없으면 자리가 있는 계정 중 이 작업까지 더한 예상 사용률(5시간과 7일 중 큰 쪽)이 가장 낮은 것. 고른 계정의 한도 값이 30분(`USAGE_STALE`)보다 오래됐으면 그 계정만 다시 읽고 한 번 더 고름. 읽히지 않는 계정(토큰 만료 등)은 맨 나중 |
| 유지 | `reply`는 그 작업의 계정 그대로 (`--account`로만 바꿈). `--from`은 새로 고름 |
| 거부 | 정한 계정에 자리가 없으면 자리를 쓰는 작업, 사용률, 비어 있는 계정을 보여 줌. 모든 계정에 자리가 없으면 계정마다 이유를 보여 줌 (종료 코드 75) |
| `--queue` | 자리가 없으면 `~/.agent-hub/queue/<id>/`에 두고 자리가 나면 스스로 시작. 먼저 넣은 작업이 먼저: 기다리는 계정의 자리(`any`면 모든 계정, `MAX_TASKS`를 기다리면 모든 작업)와 체크아웃은 뒤에 넣은 작업도, `--queue` 없이 바로 시작하는 작업도 못 가져감(`… goes first`로 거부, 종료 코드 75). `--worktree` 작업과 끝난 작업의 `reply`는 체크아웃 순서에 안 걸림. 작업 폴더가 사용 중이거나 `reply`할 작업이 실행 중일 때도 기다림. 그 밖의 오류는 `failed`로 남고 `proj status`가 하루 동안 보여 줌 |
| 실행 | 호스트의 백그라운드 프로세스 하나(`queue/run.log`). 재부팅 등으로 끊기면 `proj wait <대기 id>`나 `proj idle`(30분마다)이 다시 띄움 |

## 설정과 파일

| 항목 | 기본값 | 바꾸는 곳 |
|---|---|---|
| `WORKSPACE_ROOT` | `~/workspace` | `~/.agent-hub/config` 또는 환경변수 |
| `HARNESS_DIR` | `$WORKSPACE_ROOT/harness` | 〃 |
| `MAX_TASKS` | `2` (전체 동시 실행. 넘으면 거부. `proj`가 실행마다 config를 읽으므로 재시작 없이 바로 반영, `proj status` 첫 줄에 표시) | 〃 |
| `HEAVY_SLOTS` | `2` (동시에 돌 빌드·테스트 수. "빌드·테스트 순서") | 〃 |
| `TASK_CONTEXT_MAX` | `200000` (작업이 멈추는 context 토큰. 90%에서 마무리하라고 먼저 알림. 새로 시작하는 실행부터 적용) | 〃 |
| `USAGE_MAX` | `0.95` (Claude·Codex 계정의 한도 중 하나라도 넘으면 새 작업 거부) | 〃 |
| `USAGE_PLAN_MAX` | `0.90` (Claude 계정의 현재 사용률 + 작업들이 더 쓸 예상량이 넘으면 새 작업 거부). 계정 하나만 다르게: `"0.90 sosin=0.98"`(최대 0.98) | 〃 |
| `LARGE_SLOTS` | `1` (계정마다 동시에 돌 큰 작업 수. 계정별로는 `"1 sosin=2"`) | 〃 |
| `QUEUE_POLL` | `60` (대기 중인 작업을 다시 시도하는 간격, 초) | 〃 |
| `IDLE_HOURS` | `3` (`proj idle` 기본값) | 〃 |
| `ASK_DIRS` | 없음 (`proj ask codex --dir`가 `WORKSPACE_ROOT` 말고도 읽을 수 있는 폴더. 여러 개는 `:`로 구분) | 〃 |
| `CLEAN_HOURS` | `24` (이 시간 동안 쓰지 않은 merge된 worktree를 `proj idle`이 정리. `0`이면 자동 정리 끔) | 〃 |
| `LOG_DAYS` | `30` (끝난 지 이만큼 지난 작업의 로그를 압축하고 세션 파일을 삭제. `0`이면 끔. "로그 정리") | 〃 |
| `BROWSER_DAYS` | `30` (이 기간 쓰지 않은 Playwright 브라우저를 `proj idle`이 정리. `0`이면 끔) | 〃 |
| `BUILD_DAYS` | `3` (이 기간 쓰지 않은 빌드 폴더를 `proj idle`이 정리. `0`이면 끔) | 〃 |
| `USAGE_STALE` | `1800` (작업 시작 시 사용량 값이 이보다 오래됐으면 먼저 짧은 요청으로 갱신, 초) | 〃 |
| `RELAY_URL`, `RELAY_AUTH_FILE` | 없음 (Relay 주소, 인증 헤더 파일 경로. "Relay 문서") | `~/.agent-hub/config` |
| `AGENT_HUB_HOME` | `~/.agent-hub` | 환경변수 (계정 토큰이 있으므로 동기화 폴더에 두지 않는다) |

플러그인: `~/.agent-hub/plugins/<marketplace>/`, 프로젝트별 설정 `~/.agent-hub/projects/<name>.managed-settings.json` (`proj rm` 뒤에도 남고 `--purge`가 삭제).

참고 저장소: clone `$WORKSPACE_ROOT/refs/<repo>/`, 마운트 목록 `REFS`(프로젝트 env 파일), compose 추가 파일 `~/.agent-hub/projects/<name>.refs.yml` (`proj rm`이 함께 삭제, clone은 남김).

헬퍼 호출(`proj ask`): `~/.agent-hub/tasks/<name>/asks/<id>/` — `prompt.txt`, `answer.md`, 이미지. 한 줄 로그 `~/.agent-hub/ask.log`.

작업 기록: `~/.agent-hub/tasks/<name>/<id>/` — `prompt.txt`, `prompts.log`(지시 이력), `log.jsonl`(오래되면 `log.jsonl.gz`), `stderr.log`, `meta`, `pid`, `exit`, `transcript.md`(만들었을 때만).

## 대화 기록 (transcript.md)

| 항목 | 내용 |
|---|---|
| 원본 | Claude Code 세션 파일. 컨테이너의 `/home/node/.claude/projects`를 호스트 `~/.agent-hub/sessions/<name>/`에 바인드 마운트 (`<cwd 인코딩>/<session_id>.jsonl`, 서브에이전트는 같은 세션 ID로 기록된 파일). 나머지 Claude 설정은 볼륨 그대로 |
| 만드는 때 | `proj transcript <task>`를 실행할 때만. 세션 파일이 정리된 작업은 "로그 정리" |
| 내용 | 메시지마다 로컬 일시 · 화자(`user` 지시, `agent` 메인, `subagent <종류> (<설명>)`, `tool` 짧은 결과), 텍스트, 도구 호출 한 줄 요약(`→ Bash: …`). 시간순 |
| 빼는 것 | thinking, API 요청 기록, 3줄·300자를 넘는 도구 결과(환경변수 출력 등). `sk-ant-`·`ghp_`·`github_pat_` 등 토큰과 `*TOKEN=`·`*SECRET=`·`*PASSWORD=`·`*API_KEY=` 값, 그 프로젝트의 비밀값("비밀값 가리기")은 `[REDACTED]` |
| `proj reply` | 그 작업의 모든 실행(세션 ID)을 모아 다시 만들므로 이어진 대화가 같은 파일에 뒤에 붙음 |
| 준비 | 이 기능 이전에 만든 프로젝트는 `proj up <name>`으로 컨테이너를 다시 만들어야 마운트가 생김. 그 전 작업은 기록이 볼륨에만 있어 만들 수 없음 |

## 알려진 한계

- 상한을 넘으면 대기하지 않고 거부한다 (대기열은 3단계).
- 컨테이너의 네트워크 송신은 제한하지 않는다.
- 작업은 `bypassPermissions`로 실행된다. 컨테이너에 넣은 토큰 범위 안에서는 확인 없이 무엇이든 할 수 있다.

## 코드 구성

`bin/proj`는 설정과 명령 연결만 하고, 명령은 `lib/`에 주제별로 있다. 도움말은 각 파일 맨 위의 `#?` 줄이고, 테스트는 같은 이름의 `tests/proj/<이름>.test.sh`다.

| 파일 | 명령 |
|---|---|
| `lib/tasks.sh` | `task` `reply` `wait` `status` `logs` `transcript` (Codex 작업 포함) |
| `lib/worktrees.sh` | `diff` `close` `clean` |
| `lib/projects.sh` | `ls` `new` `add` `up` `down` `shell` `rm` `alias` `image` `build` |
| `lib/plugins.sh` | `plugin` `profile` |
| `lib/refs.sh` | `ref` (작업 전 harness pull 포함) |
| `lib/relay.sh` | `relay` |
| `lib/accounts.sh` | `account` `helper` `github` |
| `lib/usage.sh` | `usage` `model` `idle` |
| `lib/hub.sh` | `hub` |
| `lib/codex.sh` | `ask` (테스트는 `tests/ask.test.sh`) |
| `lib/actions.sh` | `actions` |
| `lib/core.sh` | 명령 없음. 여러 파일이 쓰는 이름·경로·compose·git·launchd 함수 |

명령 추가: 맞는 파일에 `cmd_<이름>` 함수와 `#?` 도움말, 이 문서에 한 줄. 빠뜨리면 `bash tests/proj.test.sh cli`가 실패한다.
