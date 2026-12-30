# 구조와 결정

맥미니(M4, 16GB, 2TB, OrbStack, 상시 가동) 한 대에서 프로젝트마다 에이전트 컨테이너를 두고, 통합 에이전트 하나가 작업을 나눠 지시한다. 사용자는 어느 기기에서든 채팅으로 지시하고 VS Code로 결과를 본다.

## 구성

```
[어디서든] 폰 · 노트북 · 집 윈도우 PC · 남의 PC(브라우저)
   ├─ 채팅: claude.ai/code, Claude 앱 ──────────────▶ 통합 에이전트 (Remote Control)
   └─ 파일·diff: VS Code Remote-SSH(Tailscale) / vscode.dev 터널 ─▶ 맥미니 ~/workspace
Mac mini
 ├─ 통합 에이전트: 호스트의 claude, bin/proj 만 호출          (2단계)
 ├─ proj-<name> 컨테이너: claude -p, harness·켠 플러그인, 실행마다 계정 토큰
 │    └─ ~/workspace/<name> (호스트와 같은 절대경로로 마운트)
 └─ ~/.agent-hub: 계정·프로젝트 설정·작업 기록
```

| 구성요소 | 위치 | 역할 |
|---|---|---|
| `bin/proj`, `lib/` | 호스트 | 프로젝트·계정·작업 관리 CLI ([proj.md](proj.md)) |
| `agent-hub:base` / `web` / `rust` / `rust-web` | 이미지 | Claude Code, gh, git, Node (+ Playwright·Chromium / + Rust·rust-analyzer / 둘 다). 코드로 자동 선택 |
| `compose/project.yml` | 프로젝트당 compose 프로젝트 `proj-<name>` | 마운트·시크릿·메모리 상한. 서비스 `agent`(에이전트), `docker`(Docker 프록시) |
| `agent-hub:dockerproxy` | 이미지 (`dockerproxy/`) | 호스트 Docker 소켓을 갖고 그 프로젝트 것만 통과시키는 API 프록시 (아래 보안 경계) |
| harness | `~/workspace/harness` → `/opt/harness:ro` | managed settings로 마켓플레이스 등록·활성화(기본 켬). 호스트에서 고치면 다음 세션부터 반영 |
| 플러그인 | `~/.agent-hub/plugins/<marketplace>/` → `/opt/plugins:ro` | `proj plugin source add`로 호스트에 git clone. 프로젝트별 managed settings(`~/.agent-hub/projects/<name>.managed-settings.json` → `/etc/claude-code/managed-settings.json:ro`)로 켜고 끄고 `env`로 옵션 전달 |
| 프로젝트별 사용자 지침 | `~/.agent-hub/hub/projects/<name>/HUB.md` | 허브가 쓰고, 허브 hook(`hub/hooks/hub-notes`)이 지시 전에 보여 줌 ([proj.md](proj.md) "HUB.md") |
| 오래 쓸 기준·지식 | Relay 서버 (`RELAY_URL`), 사본 `~/.agent-hub/hub/.relay-cache/` | 사용자가 인박스에서 승인한 것만 적용. `HUB.md`의 `relay:` 줄이 가리키는 문서를 같은 hook이 함께 보여 줌. 허브는 제안만 함 ([proj.md](proj.md) "Relay 문서") |
| 계정 | `~/.agent-hub/accounts/<alias>/`(Claude), `helpers/codex/<이름>/`(Codex), `github/`(공통 하나) | 프로젝트에 묶이지 않음. 작업마다 `proj`가 고름 ([accounts.md](accounts.md)) |

## 보안 경계

| 대상 | 프로젝트 컨테이너 | 이유 |
|---|---|---|
| Docker 소켓 | 넣지 않음. `DOCKER_HOST=tcp://docker:2375`(프로젝트별 프록시)만 | 소켓을 가진 쪽은 `/Users` 아래 무엇이든 마운트할 수 있음. 컨테이너 안 래퍼는 우회되므로 프록시가 소켓을 가짐 |
| 호스트 Docker (프록시 규칙) | 자기 프로젝트 것만 | 아래 표 |
| 호스트 `~/.ssh`, 키체인 | 넣지 않음 | git은 `GH_TOKEN`(https)으로만 |
| Claude 인증 | `setup-token` 토큰만. 컨테이너에 두지 않고 실행마다 환경변수로 넘김 | 모델 호출만 가능. 정식 로그인은 호스트에만 |
| OpenAI(Codex) 로그인 | 헬퍼 계정(`proj helper`) 전부를 `/var/agent-hub/codex/`에 쓰기 가능으로 마운트, 실행마다 하나(`CODEX_HOME`) | `ask-codex`·`proj task --codex`용 ([cli-auth-setup.md](cli-auth-setup.md)). 에이전트가 로그인 폴더를 읽는 것은 `guard`가 거부하고 토큰은 출력에서 가림(완전한 차단은 아님). Codex의 도구 호출은 시스템 훅(`cli-guard` → guard)이 통제. 호스트의 `~/.codex`는 넣지 않음 |
| 플러그인 코드·managed settings | 읽기 전용 마운트 | 플러그인 hook은 컨테이너에서 코드를 실행하므로 코드는 호스트에서만 바뀜(`proj plugin source add`·`update`). 켜는 플러그인과 옵션도 호스트 파일이라 에이전트가 바꿀 수 없음. 마켓플레이스 폴더는 모든 프로젝트에 보이지만 켜진 것만 로드됨 |
| 빌드 순서 볼륨 `agent-hub-slots` | 모든 프로젝트가 쓰기 가능으로 공유. 잠금 파일과 실행 시간(초)만 있고 명령·프로젝트 이름은 없음 | 맥미니 전체에서 차례를 정하려면 공유가 필요. 한 프로젝트가 잘못 써도 다른 프로젝트는 최대 45분 기다린 뒤 실행 ([proj.md](proj.md) "빌드·테스트 순서") |
| 브라우저 볼륨 `agent-hub-browsers` | 모든 프로젝트가 쓰기 가능으로 공유(`cargo-registry`처럼). Playwright가 받은 브라우저만 | 저장소마다 버전이 달라 이미지에 고정할 수 없음. 한 컨테이너가 브라우저 파일을 바꾸면 다른 프로젝트의 테스트도 그것을 실행함 ([proj.md](proj.md) "브라우저") |
| 권한 모드 | `bypassPermissions` (non-root) | 컨테이너가 경계. 네트워크 송신 제한은 아직 없음 (TBD) |
| 권한·훅 프로필 | managed settings(읽기 전용)에 공통 + 팀(`dev`·`marketing`) deny와 훅 | `.env` 차단(`.env.example`만), 병합은 `--merge` 작업만, 토큰·환경 출력 거부와 도구 출력의 비밀값 `[REDACTED]`. `dev`는 issue를 받은 작업만 PR 링크와 종료 전 issue 갱신을 요구(`pr-check`). 훅은 문자열 검사라 GitHub 브랜치 보호가 최종 차단 ([proj.md](proj.md) "권한·훅 프로필") |

### Docker 프록시 규칙 (`dockerproxy/server.py`)

소유는 라벨 `agent-hub.project=<name>`. 생성 요청에 프록시가 강제로 넣고(사용자가 준 값은 덮어씀), 라벨이 없으면 다른 프로젝트 것으로 본다. `agent`·`docker` 서비스 자체에는 라벨이 없어 에이전트가 건드릴 수 없다.

| API | 규칙 |
|---|---|
| `POST /containers/create` | 라벨 주입. bind 원본은 `PROJECT_DIR` 안만(심볼릭 링크를 풀어 확인, 푼 경로로 바꿔 전달). 소켓 마운트, `Privileged`, `CapAdd`, `Devices`·`DeviceRequests`, `CgroupParent`, `MaskedPaths`·`ReadonlyPaths`, `no-new-privileges` 외 `SecurityOpt`, Pid·Ipc·Userns·UTS·Cgroupns·Network의 `host`, 런타임·볼륨 드라이버 변경 거부. `container:<id>`·`VolumesFrom`·네트워크·이름 있는 볼륨은 자기 것만(없는 볼륨은 라벨을 붙여 먼저 만듦). 포트 게시(`-p`) 허용 |
| `/containers/{id}/*`, `/exec/*` | 그 컨테이너에 라벨이 있을 때만. 경로를 전체 ID로 바꿔 전달. privileged exec 거부 |
| `GET /containers/json`, `/volumes`, `/networks`, `/events` | 라벨 필터 강제 |
| 볼륨·네트워크 생성 | 라벨 주입. 볼륨 드라이버 옵션은 `type=tmpfs`만(`o=bind`로 호스트 경로를 붙일 수 있어서), 네트워크 드라이버는 bridge만. 조회·삭제·connect는 라벨이 있는 것만 |
| 이미지 pull·조회·push, `POST /build` | 허용. build는 라벨 주입, `networkmode=host` 거부, BuildKit(`/session`·`/grpc`) 미지원 → `DOCKER_BUILDKIT=0`. 비밀 같은 이름(`TOKEN`·`SECRET`·`PASSW`·`NETRC`·`API_KEY` …)이나 토큰 값(`ghp_`·`github_pat_`·`sk-ant-` …)의 build arg 거부 (이미지 history에 남음) |
| 이미지 태그 쓰기 (build `-t`, `docker tag`) | 새 이름이나 이 프로젝트가 빌드한 이미지만. `agent-hub:*`는 예약 (덮어쓰면 다른 프로젝트·프록시가 그 코드를 실행) |
| 이미지 삭제 (`docker rmi`) | 이 프로젝트가 빌드한 이미지(라벨)만 |
| 이미지 prune, import·load, commit | 거부 (이미지 캐시는 모든 프로젝트 공유) |
| `/_ping`, `/version`, `/info`, `/distribution` | 허용 |
| 그 외 (swarm, plugins, `/system/df`, prune 전부 등) | 거부 |

알려진 한계: bind 원본 확인과 데몬의 마운트 사이에 프로젝트 폴더 안 경로를 심볼릭 링크로 바꾸면 확인을 피할 수 있다(경쟁 조건, Docker API로는 막을 수 없음). 아직 아무도 받지 않은 이미지 이름(예: 새 `postgres` 태그)을 먼저 빌드해 두면 다른 프로젝트가 그것을 쓸 수 있다. 포트 게시는 프로젝트 간 충돌할 수 있다.

결정 기록(사용자 결정과 이유)은 [decisions.md](decisions.md).

## 단계

| 단계 | 내용 | 상태 |
|---|---|---|
| 1 | 이미지, compose, `proj` (new·task·reply·status·logs·diff·close), 계정 | 완료 (MacBook OrbStack에서 실제 토큰으로 확인) |
| 2 | 통합 에이전트: `hub/CLAUDE.md`·`hub/settings.json`, `proj hub` (Remote Control 서버 모드, launchd), `proj new --create` | 구현. MacBook에서 확인: 웹·폰 Remote Control, 말로 지시 → `--create` 비공개 저장소 → 작업 커밋 → push·PR. launchd 등록은 맥미니에서 |
| 3 | 이미지 생성 | `ask-codex --image` ([cli-auth-setup.md](cli-auth-setup.md)). 처음 만든 imagegen MCP는 2026-12-22 제거 |
| 3+ | `proj test` (테스트 스택), 작업 대기열 | 예정 |
| 3+ | 프로젝트별 Docker 프록시 (#3) | 구현. MacBook OrbStack에서 확인, 맥미니는 미확인 |
| 3+ | 프로젝트별 플러그인 `proj plugin` (#6) | 구현. MacBook OrbStack에서 확인(가짜 토큰: ponytail SessionStart hook `level: full`, 다른 프로젝트엔 없음, 읽기 전용). 실제 토큰 작업·맥미니는 미확인 |
| 4 | code-server, 네트워크 송신 제한 | 예정 |
