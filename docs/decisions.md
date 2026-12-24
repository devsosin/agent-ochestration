# 결정 기록

사용자가 정한 사항과 이유. 관련 기능을 바꿀 때만 참조하고, 새 결정은 아래에 한 줄 추가한다.

| 날짜 | 결정 | 이유 |
|---|---|---|
| 2026-11-18 | 컨테이너 런타임은 OrbStack | 사용자가 Docker Desktop에서 전환 |
| 2026-11-18 | 프로젝트 폴더는 호스트 `~/workspace/<name>`을 같은 경로로 바인드 마운트 | 호스트에서 VS Code·통합 에이전트가 바로 보고, worktree 절대경로가 양쪽에서 유효 |
| 2026-11-18 | 작업마다 worktree `.worktrees/<id>`, 브랜치 `agent/<id>`. 커밋까지, push·PR은 지시할 때만 | 병렬 작업 분리, 리뷰는 VS Code에서. 2026-11-19에 체크아웃 기본으로 바뀜 |
| 2026-11-18 | 동시 실행 작업 2개 (`MAX_TASKS`), 컨테이너 메모리 상한 6g | RAM 16GB |
| 2026-11-18 | 계정 여러 개: 프로젝트마다 계정 별칭 하나 | 개인(sosin)·회사(fins) 크레딧 모두 사용 가능 (사용자 결정) |
| 2026-11-18 | GitHub: 메인 에이전트는 호스트 `gh`(저장소 생성 포함), 프로젝트 컨테이너는 계정당 fine-grained 토큰(All repositories, Administration 없음) | 저장소마다 토큰을 새로 만들 필요 없이 새 저장소도 바로 작업 가능 |
| 2026-11-18 | 메인 에이전트는 사용자와 한국어로 대화(전문 용어는 영어 가능), 프로젝트 에이전트에게 주는 지시는 영어 | 사용자 결정 |
| 2026-11-18 | 사용자는 "~하게 해줘" 없이 바로 지시하고, 메인 에이전트가 이름·한글 별칭으로 프로젝트를 찾아 맡긴 뒤 기다렸다가 보고 | 사용자 결정 |
| 2026-11-18 | 삭제 등 되돌릴 수 없는 작업은 채팅에서 확인 후 `--yes`. 파이프 입력은 동의로 보지 않음 | 메인 에이전트가 `echo y \|`로 확인을 우회한 사례 |
| 2026-11-18 | 두 흐름: 기존 저장소 clone(`--repo owner/name`) / 새 워크스페이스에 저장소 여러 개(`--workspace` + `proj add`). 워크스페이스 작업은 저장소별 worktree, 여러 저장소에 걸친 작업은 루트에서 하나씩 | 사용자 요청. 상위 CLAUDE.md가 자동으로 읽혀 루트 지침이 저장소 작업에도 적용됨 |
| 2026-11-18 | 유휴 컨테이너(작업·셸·활동 없이 3시간)는 launchd로 30분마다 자동 중지, 다음 작업 때 자동 시작 | RAM 16GB에서 메모리 확보 (사용자 요청) |
| 2026-11-18 | 사용량: 작업 로그의 `rate_limit_event`로 계정별 5h·7d 사용률 추적, 95% 이상이면 새 작업 거부. 계정·모델은 프로젝트별로 중간에 변경 | 사용자 요청. 별도 API 없이 claude 출력만 사용 |
| 2026-11-18 | SeaDrive는 설정·이미지 공유용. 코드 동기화에 쓰지 않음 | 코드는 맥미니에만 두고 SSH로 직접 봄 |
| 2026-11-18 | 이미지 생성은 별도 서비스(MCP)로 제공, OpenAI 인증은 그 서비스에만 | 로그인 토큰 동시 갱신 충돌·노출 방지 (3단계) |
| 2026-11-19 | 프로젝트 에이전트가 호스트 Docker를 쓴다(모든 프로젝트 기본). 자기 프로젝트 것만: 프로젝트별 프록시 사이드카가 소켓을 갖고 라벨로 소유를 판단 | 테스트 DB·compose 스택이 필요. 메인 에이전트는 채팅·검토용, 프로젝트 에이전트에는 넉넉한 권한, 통제는 harness (사용자 결정, #3) |
| 2026-11-19 | 포트 게시(`-p`) 허용, `--network host`·이미지 삭제·prune 금지 | 프론트엔드 디버깅용 localhost. OrbStack의 host 네트워크는 맥과 같지 않음. 이미지 캐시는 공유 (사용자 결정) |
| 2026-11-19 | `proj rm`은 라벨 붙은 컨테이너·네트워크·볼륨까지 삭제, `proj down`은 그 컨테이너를 멈춤. `proj idle`은 그 컨테이너를 활동으로 보지 않고 에이전트와 함께 멈춤 | 프로젝트는 compose·시드로 다시 띄울 수 있게 구성 (사용자 결정). 잊힌 DB가 메모리를 계속 쓰지 않게 |
| 2026-11-18 | imagegen: 호스트 MCP 서버가 호스트 Codex의 ChatGPT(Plus) 로그인으로 생성, Codex는 셸 없이 읽기 전용, 결과는 URL로 내려받기 | 사용자가 API 키 대신 구독 OAuth를 원함. 별도 컨테이너·로그인 없이 호스트 하나만 인증 보유 |
| 2026-11-19 | 대화 기록은 작업 폴더의 `transcript.md`(일시 포함)로 남긴다. 원본은 Claude Code 세션 파일: 컨테이너 `~/.claude/projects`만 `~/.agent-hub/sessions/<name>/`에 바인드 마운트하고, `proj`가 호스트에서 만든다. DB·컨테이너 안 스킬·스크립트는 쓰지 않음. 보관은 `proj rm --purge` 전까지 (#2) | 사후 확인용. 세션 기록에 줄마다 `timestamp`가 있고 서브에이전트 기록도 같은 곳에 남음. 에이전트가 직접 남기면 빠뜨리거나 토큰을 씀 (사용자 결정) |
| 2026-11-19 | 작업은 체크아웃에서 기본 브랜치로부터 `agent/<id>`를 만들어 커밋. 커밋 안 된 변경이 있거나 같은 폴더에 실행 중인 작업이 있으면 거부. 워크스페이스 `--repo`도 같은 규칙. worktree는 `proj task --worktree`로 명시할 때만, 서브에이전트 병렬은 Claude Code worktree 격리(`isolation: worktree`) (#1) | 프로젝트당 에이전트 하나(1:1). VS Code에서 폴더 하나로 리뷰, worktree가 쌓이지 않음 (사용자 결정) |
| 2026-11-19 | 플러그인은 호스트 `~/.agent-hub/plugins/`에 git clone해 모든 컨테이너에 읽기 전용으로 올리고, 프로젝트별 managed settings로 켜고 끈다. 옵션은 settings `env`, harness는 기본 켬(`rm`으로 끌 수 있음). 메인 에이전트는 `proj plugin source add`·`update`·`ls`를 바로 실행, 프로젝트별 `add`·`rm`은 사용자 승인 후 (#6) | 컨테이너 안에서 플러그인을 설치할 수 없다는 프로젝트 에이전트 보고. managed settings는 신뢰 확인이 없어 `claude -p`에서도 동작, 버전은 호스트에서 고정 (사용자 결정) |
| 2026-11-19 | 이어서 작업: 같은 세션은 `proj reply`, 새 세션은 `proj task --from <task>`(그 작업 브랜치에서 새 브랜치). 세션이 없을 때 reply가 자동으로 새 세션을 만들지 않음. 예전 볼륨 세션은 사용자가 1회 수동 복사 (#11) | #8 전환 때 컨테이너 재생성으로 볼륨 세션이 가려져 reply가 실패한 사례. 다시 생기지 않는 1회성 원인 (사용자 결정) |
| 2026-11-23 | 메인 에이전트 계정 전환은 `proj hub use <alias>`(설정 변경 + 서비스 재시작), 사용자만 실행. 채팅 기록은 옮기지 않고 작업 상태(`proj`)로 이어 감. hub는 자기 계정 80% 이상이면 안내 (#14). 주제별 채팅방은 Remote Control 서버 모드로 이미 가능 (#15 종료) | 한도에 걸리면 hub 대화도 막힘 (사용자 결정) |
| 2026-11-25 | 권한·훅을 공통 / 개발팀(`dev`) / 마케팅팀(`marketing`) 프로필로 나누고 `proj new --profile`로 적용. 공통: `.env` 읽기·쓰기 금지(`.env.example`만), 작업 기록은 프로젝트 `log/YYYY-MM.md`에 한 줄(도구 사용 내역은 기록 안 함). 개발팀: issue, push, PR 생성 허용, 병합은 사용자가 요청할 때 `proj task --merge`로 순서대로 (#17) | 사용자 결정 |
| 2026-11-25 | 작업 기록은 Markdown 표: `dev`는 `일시 \| 이슈·PR \| 작업내용 \| 브랜치`, `marketing`은 `시각 \| 에이전트 \| 내용 \| 참조`, 워크스페이스는 루트에 하나로 `대상` 열 추가. 컨테이너 시간대 KST | 사용자 결정 |
| 2026-11-25 | 공통 가드에 작업 폴더 경계(파일 도구), `.claude/settings*.json` 쓰기 차단, 기본 브랜치 직접 commit 차단, commit 전 비밀값 검사 추가, 세션 시작 때 최근 작업 기록. `rm -rf` 공통 deny·게시 API 호스트 차단·컨테이너 workspace 신뢰 등록은 하지 않음 (#19) | 사용자 결정 |
| 2026-11-25 | 병합 예외는 `proj task --merge` 하나: 원격 없는 저장소의 기본 브랜치 로컬 `git merge`도 그 작업에서만, 작업 기록 행은 병합 작업이 기본 브랜치에 바로 commit(로그 전용 브랜치 안 씀) (#23) | 사용자 결정 |
| 2026-11-25 | 프론트엔드용 Playwright: `base` 이미지에 Playwright MCP와 Chromium·시스템 라이브러리(rust도 상속). 에이전트 브라우저는 headless·isolated MCP (#25) | 사용자 요청, 별도 이미지 대신 base |
| 2026-11-27 | 참고 저장소: `$WORKSPACE_ROOT/refs/<repo>` 전용 clone을 연결한 프로젝트 컨테이너에만 `/refs/<repo>` 읽기 전용으로. `proj task`·`reply` 직전 호스트에서 pull(실패해도 진행), 안내는 워크스페이스 CLAUDE.md (#30) | 참고용 코드를 에이전트가 고치지 않게, 작업 브랜치와 부딪히지 않게, 다른 계정 프로젝트에 안 보이게 (사용자 결정) |
| 2026-11-27 | 이미지를 개발 환경별로 나눔: `base` / `web`(Playwright) / `rust`(+ rust-analyzer, LSP 플러그인 자동) / `rust-web`. `Cargo.toml`·`package.json`으로 자동 선택, 마케팅은 `base`. #25의 base 포함 결정을 바꿈 (#29) | Rust 컨테이너에 브라우저(약 1.1GB)가 필요 없고, 프론트에는 rust가 필요 없음 (사용자 결정) |
| 2026-11-27 | Rust 검사는 개발 프로필 훅(`rust-check`): 수정 직후 SQL 상태 문자열, 작업 끝에 fmt·clippy(`--workspace`, 한 번만 막음). ponytail audit은 리팩토링 때만, 지도 길이는 늘리지 않음 (#28) | 규칙을 CLAUDE.md에 길게 적지 않고 작업 중에 강제. 마케팅 프로필에는 불필요 (사용자 결정) |
| 2026-11-27 | knowledge MCP: 공유 네트워크 대신 켠 프로젝트 네트워크에만 서버 연결, 프로젝트별 토큰 → 최대 sensitivity(기본 `internal`, `confidential`은 사용자 확인), 쓰기는 `propose_update` PR만, 서버 수명주기는 `proj knowledge`, 지식 저장소는 `refs/` clone (#34) | 계정·프로젝트 경계 유지, 사실 변경은 항상 사용자 리뷰 (사용자 결정) |
| 2026-11-28 | harness는 플러그인 캐시를 쓰지 않고 매 실행 `--plugin-dir /opt/harness/plugins`로 로드, `proj task`·`reply` 직전에 호스트 checkout을 pull(5분 중복 방지, 실패는 경고). 참고 저장소·knowledge도 같은 시점에 pull (#37) | Claude Code가 managed 플러그인을 처음 설치한 복사본으로 계속 써서 최신 harness가 반영되지 않았음 (사용자 요청) |
| 2026-11-29 | 이미지에 빌드한 `image/` git tree를 라벨로 붙이고, 작업 시작·`proj plugin <name> ls`에서 컨테이너 이미지가 호스트 checkout보다 오래되면 경고 (#43) | 호스트 `proj`만 pull하고 이미지를 안 다시 빌드하면 설정(호스트)과 로더(이미지)가 어긋나 플러그인이 모두 빠졌음. 자동 빌드는 수 분 걸려 하지 않음 |
| 2026-12-01 | 허브 응답: 문장 구조는 한국어, 영어가 자연스러운 IT 전문용어(base branch, merge, worktree 등)는 번역하지 않고 영어로 (#45) | 사용자는 영어에 능숙, 번역한 용어가 오히려 읽기 어려움 (사용자 결정) |
| 2026-12-01 | CD는 프로젝트 init 때 묻지 않고 사용자가 원할 때만 `harness:github-cd` 스킬로 진행. 등록 후 허브가 `proj actions`로 Actions 설정 이름만 비교(값은 안 읽음). 릴리스 병합은 허브가 PR 번호·base를 밝혀 묻고, 그래도 막히면 사용자가 PR 번호를 직접 말하도록 안내(권한 규칙은 넓히지 않음) (#49) | 7개 저장소 CI/CD 이전에서 CD 설정 누락·variable/secret 이름 어긋남이 뒤늦게 발견됐고, 릴리스 병합이 auto-mode 분류기에 두 번 막혔음 (사용자 결정: 문구 안내) |
| 2026-12-01 | 토큰을 build arg·ENV·COPY로 넣는 이미지 빌드는 프록시(build arg)와 guard 훅(Dockerfile)이 거부. 자기가 빌드한 이미지는 `docker rmi` 허용. buildx는 이미지에 넣지 않음 (#47) | 비공개 의존 Dockerfile 검증에 토큰을 build arg로 넘겨 이미지 레이어에 남았고, 지울 수도 없어 사용자가 직접 지우고 토큰을 교체했음. 그런 Dockerfile은 CI release가 빌드 (사용자 결정) |
| 2026-12-03 | 실행 중인 작업이 있는 체크아웃에 새 요청: 같은 계열(이어지는 작업·같은 PR 수정)은 기다렸다가 `proj reply`, 별개 작업은 허브가 사용자에게 물은 뒤 `--worktree`로 병렬. 병렬 PR은 합칠 때 diff로 겹침 확인. 커밋 안 된 변경이 있으면 worktree로 우회하지 않고 사용자에게 알림. worktree 작업은 PR 병합 전 `proj close` 안 함 (#55) | 사용자가 병렬을 따로 말하지 않고 지시하는 경우가 많음. 허브가 worktree 작업을 먼저 닫아 같은 세션·PR 브랜치로 이어 가지 못했음 (사용자 결정) |
| 2026-12-03 | 맥미니는 자동 로그인 사용 (FileVault 끔) | 재부팅 후 OrbStack·허브가 무인으로 다시 떠야 함 (사용자 결정) |
| 2026-12-03 | 프로젝트 에이전트 세션은 폰에서 직접 보지 않고 `proj logs`·`transcript.md`로 확인 | 지금은 로그·transcript로 충분 (사용자 결정) |
| 2026-12-03 | 작업 시작 전 프로젝트 checkout을 fetch하고 `origin/HEAD`를 원격에서 다시 읽어, 원격의 최신 default branch에서 `agent/<id>`를 만듦 | 원격에서 default branch를 바꾸거나 새 커밋이 올라와도 clone 당시 브랜치·커밋에서 작업이 시작됐음 (사용자 결정) |
| 2026-12-04 | 최종 병합 브랜치 이름은 `main`으로 통일. `proj`·guard hook에서 `master` 처리 제거(원격 default branch는 그대로 `origin/HEAD`로 따라감) | 사용자 결정 |
| 2026-12-08 | 허브는 작업(세션) 하나에 이슈 3~4개(또는 PR 3개)까지 맡기고, 다음 묶음은 `proj task --from`으로 새 세션. 하위 에이전트는 foreground로 기다리고, 작업이 만든 캐시·스크래치 컨테이너·임시 파일은 작업 끝에 정리 (#61) | 이슈 약 10개를 한 세션에 맡기자 후반 규칙 준수가 흐트러짐. 백그라운드 하위 에이전트가 세션 종료로 중단돼 미커밋 worktree가 남음 (사용자 결정) |
| 2026-12-11 | 허브는 파일 전송(SendUserFile)을 쓰지 않고, 스크린샷·PNG·HTML mockup은 비공개 claude.ai Artifact 페이지로 게시해 보고에 URL을 적음. 파일은 프로젝트 에이전트가 `docs/refs/screens-<date>/`에 만들고 게시는 허브가 함 (#63) | Remote Control 세션은 project thread가 아니라 보낸 파일을 둘 곳이 없어 소유자가 review mockup을 볼 수 없었음 (사용자 결정) |
| 2026-12-11 | 허브 `hub/settings.json` allow에 Artifact 도구(`mcp__claude-artifacts__` 조회·게시·asset 업로드) 추가. 삭제(`delete_artifact`)는 넣지 않음 (#63) | artifact는 기본 비공개이고 게시만 하므로 위험이 낮음. 게시마다 승인 창이 뜨지 않게 (사용자 결정) |
| 2026-12-15 | Codex CLI를 모든 이미지에 넣고 headless 래퍼(`ask-codex` 읽기 전용·`--write`·`--image`)로 호출. 인증은 구독 OAuth만(API 키 없음), 계정별 `accounts/<alias>/codex`를 쓰기 가능으로 마운트, 로그인은 `proj account login`(사용자만). 허브는 `proj ask`(읽기 전용, 결과·이미지는 ask 폴더), 구현 위임(`--write`)은 작업 안에서 프로젝트 에이전트만. 전체 diff 교차 리뷰에는 쓰지 않음. 2026-11-18 "OpenAI 인증은 imagegen에만"을 바꿈(호스트 로그인은 여전히 imagegen 전용) | 이미지·에셋 생성, 파일 탐색·좁은 구현을 Claude 한도 밖으로 넘김 (사용자 결정) |
| 2026-12-15 | 헬퍼에 쓰기·이미지 권한: `ask-codex --write`(full access)·`--image`. 통제는 시스템 훅: Codex의 모든 도구 호출을 `cli-guard`가 Claude guard 규칙에 넣음(Codex managed requirements). 허브 `proj ask`는 읽기 전용 + `--image` | 폴더 구조 조사 보고, 이미지, 좁은 구현을 맡기려면 쓰기 권한이 필요 (사용자 결정) |
| 2026-12-15 | `proj usage --refresh`가 Claude와 함께 계정별 Codex 한도도 읽는다: 모델 호출 없이 Codex app-server `account/rateLimits/read`. 표시만 하고 작업은 막지 않음 | 헬퍼 사용량을 Claude와 같은 곳에서 확인 (사용자 요청) |
| 2026-12-16 | 작업 ID `yymmdd-HHMMSS-NNNN`(무작위 4자리), ask ID `yymmdd-HHMMSS-NNNN-<tool>`. ID는 작업 폴더를 `mkdir`로 만들어 선점 | 같은 초에 들어온 작업이 같은 ID·브랜치를 받아 다른 작업 폴더로 요청이 들어감 (사용자 결정) |
| 2026-12-16 | Codex 로그인을 Claude 계정에서 떼어 헬퍼 계정으로 따로 나열(`~/.agent-hub/helpers/<tool>/<이름>/`, `proj helper ls\|login\|logout\|rm\|use`). Claude 계정은 헬퍼 계정 하나를 연결하고, 여러 Claude 계정이 하나를 공유할 수 있음(같은 폴더 마운트, 복사 안 함). 기존 `accounts/<alias>/codex`는 자동으로 옮김. `proj usage`는 헬퍼 계정별 한도를 따로 보여 주고, 읽기 실패는 `error:`, 안 읽은 로그인은 `not checked yet`으로 표시. 2026-12-15 "계정별 `accounts/<alias>/codex`"를 바꿈 | Claude 계정처럼 따로 관리하고 한 Codex 계정을 여러 계정이 같이 쓰려고 (사용자 요청) |
| 2026-12-16 | 허브가 `proj task <name> --codex`로 작은 작업을 Codex에 바로 맡김: Claude 작업과 같은 브랜치·worktree·기록, Codex가 `agent/<id>`에 commit, 병합·push·PR 없음(`--merge` 불가), Claude 대신 그 Codex 계정의 한도를 `USAGE_MAX`로 검사, `proj reply`는 같은 Codex 스레드를 이어감. 2026-12-15 "구현 위임(`--write`)은 작업 안에서 프로젝트 에이전트만"에 허브의 Codex 작업을 더함(`proj ask`는 여전히 읽기 전용) | 허브가 Claude 한도 없이 작은 작업을 시키고, 프로젝트 에이전트는 계속 `ask-codex`로 Codex를 부름 (사용자 요청) |
| 2026-12-16 | `proj usage --refresh`는 Claude 계정 확인과 헬퍼 계정 한도 읽기를 모두 동시에 실행 | 느려서 (사용자 요청) |
| 2026-12-22 | 허브는 모델을 작업 범위로 고른다(`opus`·`sonnet`·`haiku` alias, 최신 모델은 공식 문서로 확인). 한도 때문에 작은 모델로 낮추지 않고, 80% 이상이면 병렬 축소 → 작업 나누기 → 대기·계정 전환 순서. 작업별 `proj task --model`(그 작업의 `reply`까지 유지)을 추가 | 한도 거부는 모델과 무관하고, 프로젝트 단위 모델만으로는 다른 작업에도 적용됨 (사용자 결정, #73) |
| 2026-12-22 | imagegen MCP 제거(호스트 서버, `proj imagegen`, 이미지의 MCP 설정). 이미지 생성·편집은 Codex CLI(`ask-codex --image`, `proj ask … --image`)로만. 2026-11-18 이미지 생성 결정 두 개를 바꿈 | MCP는 사용성이 떨어지고 Codex CLI가 더 나음 (사용자 결정) |
| 2026-12-22 | `hub/CLAUDE.md`를 절반으로 줄임: 규칙·승인 경계·코드만으로 알 수 없는 사실만 남기고, 배경 설명·중복·명령 옵션은 뺌(옵션은 `proj <command> --help`, 거부 사유와 다음 행동은 `proj` 메시지). `proj help`와 docs는 작업·프로젝트·설정·계정·머신으로 묶음 | 모델 성능이 좋아져 자세한 지시가 필요 없고, 매 대화 컨텍스트를 아낌 (사용자 요청) |
| 2026-12-22 | 허브는 대화에서 프로젝트의 첫 작업을 맡기기 전에 `<프로젝트 폴더>/HUB.md`(있으면)와 루트 `CLAUDE.md`를 읽는다. `HUB.md`: 현재 범위, 소유자 선호, 금지선, 작업 종류별로 먼저 읽을 문서. 허브는 그 작업에 필요한 지침만 골라 짧게 전달하고 파일을 prompt에 옮기지 않음(컨텍스트 절약). 오래 갈 결정은 프로젝트 에이전트가 `HUB.md`에 추가 | 사용자가 말한 내용이 무시되고 비효율적인 작업이 반복됨 (사용자 결정) |
| 2026-12-23 | 에이전트의 환경·토큰 출력을 막는 것(PreToolUse, 기존 `guard`에 추가)과 도구 출력의 비밀값을 가리는 것(PostToolUse `secrets redact`)을 모든 프로젝트에 적용. 가리는 쪽이 본 방어. `log.jsonl`은 쓰기 전에, `transcript.md`는 만들 때 거름. 기존 로그 정리와 토큰 교체는 소유자가 함 | 에이전트가 `env \| grep hub`로 `GH_TOKEN`을 출력해 모델과 `log.jsonl`에 남음 (사용자 결정) |
| 2026-12-23 | `HUB.md`는 현재 상태, 사용자가 중요하게 말한 것, 지시에 필요한 지식만 담는 최신본(결정 기록·날짜·이력은 쌓지 않음)으로, 허브가 직접 쓰고 허브 hook이 지시 전에 보여 주고 지시 후에 갱신을 확인. 위치는 `~/.agent-hub/hub/projects/<name>/HUB.md`, 허브 쓰기 권한은 이 폴더만. 2026-12-22의 "프로젝트 폴더에 두고 프로젝트 에이전트가 추가"를 바꿈 | 허브가 지시할 때 지침을 잊어 사용자가 같은 말을 반복함 (사용자 결정). 위치는 checkout을 더럽히면 `proj task`가 거부하기 때문 |
| 2026-12-23 | 개발 프로필 hook `pr-check`: PR에 issue 링크나 `No issue: <이유>`를 요구하고, PR 생성·병합 뒤 issue 체크박스·닫힘·epic 갱신을 알림. release PR은 제외, 실패하면 통과, 마케팅에는 넣지 않음 | 규칙이 harness skill에만 있어 가끔 빠짐: living_world에서 체크 없이 닫힌 issue 7개, issue 없는 PR 4개 (사용자 결정) |
| 2026-12-23 | `pr-check`는 issue를 받은 작업에만 동작: PR에 링크를 요구하고, 종료 전에 그 issue를 갱신하게 함. issue 없는 작업은 막지 않음. 앞의 "모든 PR에 요구"를 바꿈 | issue 없이 맡기는 작업도 있음 (사용자 결정) |
| 2026-12-24 | 허브의 일하는 기준과 지식은 Relay로, `HUB.md`에는 현재 상태·금지선 몇 줄·읽을 Relay 문서 이름(`relay:` 줄)만. 허브는 Relay에 제안만 하고 사용자가 인박스에서 승인한 것만 적용. hook이 지시 전에 문서를 함께 보여 주고, 서버가 안 되면 받은 시각을 표시한 사본을 쓰며 막지 않음. `relay:` 줄이 없는 프로젝트는 그대로. 2026-12-23 `HUB.md` 결정의 "중요하게 말한 것, 지시에 필요한 지식"을 이런 프로젝트에서 바꿈 | 오래 쓸 기준은 사용자가 승인한 것만 적용되게 (사용자 결정). 주소와 키 파일 경로는 공개 저장소라 설정으로만 |
| 2026-12-24 | `rust-check stop`은 브랜치가 바꾼 `.rs`가 있을 때만, 바뀐 crate만 clippy하고 통과한 코드는 건너뜀. 전체 clippy·테스트는 PR 전 verify에서. 2026-11-27의 "작업 끝에 clippy(`--workspace`)"를 바꿈 | 여러 작업이 맥미니에서 전체 검사를 동시에 돌려 밀림. 파일 시각으로 판단해 문서만 고친 worktree 작업도 전체 검사를 돌렸음 (사용자 결정) |
