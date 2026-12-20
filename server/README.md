# UniOTP Sync v1

Cloudflare Worker가 인증과 버전 검사를 담당하고 D1에 보관함별 최신 암호문 한 건을 저장한다. 운영 주소는 [uniotp-sync.aod-jo.workers.dev](https://uniotp-sync.aod-jo.workers.dev/health)다. `GET /health`는 Worker와 프로토콜 버전만 확인한다. D1까지 확인하려면 아래 연동 테스트를 실행한다.

[Apple 앱](../UniOTP/Sync/AppleVault.swift)과 [Windows 및 Android 앱](../clients/README.md)은 같은 암호문 형식과 Apple 계정 인증을 사용한다. 사용자가 동기화를 활성화하기 전에는 기존 계정을 전송하지 않는다.

## Apple 로그인

[서비스 ID 설정](https://developer.apple.com/help/account/capabilities/configure-sign-in-with-apple-for-the-web/)에서 네이티브 앱 `dev.junx.UniOTP`와 웹 서비스 `dev.junx.uniotp.web`을 같은 그룹에 연결한다. 웹 콜백은 `https://uniotp-sync.aod-jo.workers.dev/v1/apple/callback`이다. Worker의 `APPLE_KEY_ID`와 `APPLE_PRIVATE_KEY`는 Cloudflare secrets에만 설정한다. 새 키로 교체할 때는 두 값을 함께 갱신한다. 소스, 설정 파일, CI 로그에 원본 키를 넣지 않는다.

- `POST /v1/apple/start`는 5분간 유효한 로그인 요청을 만든다. 네이티브 앱은 nonce를 Apple 인증 요청에 사용한다. 웹은 [Apple 인증 코드 흐름](https://developer.apple.com/documentation/signinwithapplerestapi/request-an-authorization-to-the-sign-in-with-apple-server.)으로 시스템 브라우저를 열고, 콜백이 state를 확인한 뒤 Apple 토큰 엔드포인트에서 인증 코드를 교환한다.
- [Apple ID 토큰 검증](https://developer.apple.com/documentation/signinwithapple/verifying-a-user) 시 공개 키, 서명, issuer, audience, 발급·만료 시간, nonce와 sub를 확인한다. 웹에서는 콜백 화면의 일회용 번호와 앱이 가진 proof가 모두 필요하다. `POST /v1/apple/finish`가 로그인 요청을 한 번만 소비하고 30일짜리 기기 세션을 발급한다. 발급한 세션은 별도 로그아웃 또는 만료 때까지 유효하다. Apple의 권한 철회 알림을 실시간으로 처리하지 않는다.
- D1의 `vaults.owner_hash`는 검증한 sub에서 만든 해시다. 이메일이나 사용자 이름으로 합치지 않는다. Apple 보관함의 모든 읽기와 변경에 기존 Bearer 인증 토큰과 `X-UniOTP-Session` 헤더가 모두 필요하다. 해당 계정의 최초 POST는 초대 없이 허용한다. 기존 초대 방식은 owner가 NULL인 행에만 접근한다.
- 새 기기는 P-256 임시 공개 키를 `request`로 올린다. 두 기기는 공개 키의 SHA-256 앞 6바이트를 12자리 16진수로 표시한다. 사용자가 일치 여부를 확인하고 승인한 후에만 연결된 기기가 복구 키를 암호화한다. 두 기기는 ECDH 공유 비밀로 HKDF-SHA256을 적용한다. salt는 UTF-8 `UniOTP/approval/v1`, info와 AES-GCM의 AAD는 요청 ID의 UTF-8 문자열이다. 암호문은 송신 기기의 X9.63 공개 키 65바이트, nonce 12바이트, 암호화된 키 32바이트, 태그 16바이트 순서로 결합해 Base64로 전달한다. `receive`는 요청한 세션만 사용할 수 있다.
- `pending`, `approve`는 이미 연결된 기기의 보관함 인증 토큰도 확인한다. `logout`은 기기 세션과 그 세션의 승인 요청을 삭제한다. 만료된 세션 및 승인 요청은 조회 시 거부하고 다음 로그인 시작 때 정리한다.

## 설치 및 검증

Node.js 24에서 이 폴더를 기준으로 실행한다.

```sh
npm ci
npm run check
npm test
npm run migrate:local
npm run dev
```

별도 터미널에서 아래 명령을 실행한다. macOS의 Swift 컴파일러와 CryptoKit이 필요하다. 로컬 포트는 8787이다.

```sh
cd server
npm run interop:local
```

운영 환경은 `wrangler.jsonc`의 aod_jo 계정과 APAC D1을 사용한다. 기존 리소스를 재사용한다. 운영 테스트는 임의의 테스트용 보관함 하나를 생성하고 마지막에 삭제한다. 실제 사용자의 키나 계정을 읽지 않는다.

```sh
npm run migrate:remote
npm run deploy
npm run interop:remote
```

## 기존 초대 방식의 신규 등록과 기기 연결

1. 운영자가 `npm run --silent invite:remote`로 24시간 동안 유효한 일회용 초대 코드를 발급한다. 로컬에서는 `invite:local`을 사용한다. 출력값은 비공개 경로로 전달한다. CI 로그에 남기지 않는다. D1에는 초대 코드의 해시만 들어간다. 만료된 미사용 초대는 다음 발급 시 정리된다.
2. 첫 기기가 `VaultClient.newRecoveryKey()`로 새 복구 키를 생성한다. 생성 요청 전에 기기 전용 보안 저장소에 보관하고 사용자가 별도로 백업할 수 있게 한다. 복구 키를 비밀번호로 대체하거나 서버에 보내지 않는다.
3. `VaultClient(recoveryKey:)`로 클라이언트를 만들고 `create(_:invite:)`를 호출한다. 결과가 불확실하면 같은 키로 먼저 조회한다. 초대 코드는 최초 등록에만 필요하다.
4. 다음 기기는 신뢰할 수 있는 별도 경로로 전달받은 복구 키로 `fetch()`를 호출한다. 복호화하고 문서를 검증한 후에만 로컬에 반영한다. 다른 사람이 제공한 보관함에 로컬 계정을 자동 업로드하지 않는다.
5. 수정 시 마지막으로 검증한 버전을 `update(_:replacing:)`에 넘긴다. 충돌 시 최신 문서를 읽어 변경 사항을 병합한 뒤 다시 저장한다. Keychain 조회 실패나 오프라인 상태를 삭제로 해석하면 안 된다.

## API

모든 보관함 요청은 HTTPS의 `/v1/vault`를 사용한다. `Authorization: Bearer <64자리 소문자 hex 인증 토큰>`을 헤더에 넣는다. URL, 쿼리, 로그에 키를 기록하지 않는다. 본문이 있으면 `Content-Type: application/octet-stream`을 사용한다. 버전은 큰따옴표로 감싼 양의 정수 ETag다.

| 메서드 | 추가 헤더 | 본문 | 성공 |
|---|---|---|---|
| POST | `X-UniOTP-Invite` | 버전 1 암호문 | 201, ETag `"1"` |
| GET | 선택 사항인 `If-None-Match` | 없음 | 200 및 암호문 또는 304 |
| PUT | 현재 버전 `If-Match` | 다음 버전 암호문 | 204 및 새 ETag |
| DELETE | 현재 버전 `If-Match` | 없음 | 204, 서버의 해당 행 삭제 |

- 401은 인증 헤더 오류, 403은 등록 거절, 404는 해당 토큰으로 찾을 수 있는 보관함이 없다는 뜻이다.
- 412는 쓰기 조건 불일치, 428은 버전 누락이다. 서버는 이전 버전으로 덮어쓰거나 삭제하지 않는다. 413은 크기 초과, 415는 잘못된 본문 형식이다.
- 429는 Retry-After 이후 재시도한다. IP당 분당 전체 120회, 등록 10회로 설정했다. [Workers Rate Limiting](https://developers.cloudflare.com/workers/runtime-apis/bindings/rate-limit/)은 데이터센터별로 적용되는 근사치다.
- 503이나 연결 실패 뒤에는 저장 결과를 조회한 후 재시도한다. 서버는 최신 문서만 제공하며 이력 복원이나 자동 병합을 제공하지 않는다.

## 암호문과 호환성

| 항목 | v1 규격 |
|---|---|
| 복구 키 | 32바이트 난수. 기기 간 전달 형식은 패딩을 포함한 표준 Base64 |
| 키 파생 | HKDF-SHA256 입력은 디코딩한 복구 키, salt는 UTF-8 `UniOTP/v1`, 출력은 각각 32바이트 |
| 인증 토큰 | info가 `authentication`인 파생 키의 소문자 hex |
| 암호화 키 | info가 `encryption`인 파생 키의 원본 바이트 |
| 암호화 | AES-256-GCM. 저장할 때마다 새 12바이트 무작위 nonce 사용 |
| AAD | 저장할 버전이 2라면 UTF-8 `UniOTP/v1/2`. 따옴표나 앞자리 0 없음 |
| 전송 본문 | nonce 12바이트 + 암호문 + 태그 16바이트. 합계 최대 262,144바이트 |
| D1 키 | UTF-8 `auth:`와 인증 토큰을 이어 붙인 값의 SHA-256 소문자 hex. 미사용 초대는 `invite:` 접두사 사용 |

평문은 UTF-8 JSON이다. 루트 필드로 정수 `format` 1, 표시 순서대로 정렬한 배열 `accounts`, 명시적으로 삭제한 UUID 배열 `deleted`가 있다. 각 계정은 아래 필드를 모두 포함한다.

| 필드 | 형식 |
|---|---|
| id | 기기 간 유지되는 UUID. Apple의 secretID에 대응 |
| issuer, account | 문자열 |
| secret | OTP 비밀키 원본 바이트를 표준 Base64로 인코딩한 문자열 |
| algorithm | SHA1, SHA256 또는 SHA512 |
| digits, period | 1~9 정수 및 양의 정수 초 |
| createdAtMs | Unix epoch 기준 정수 밀리초 |

동일한 UUID를 중복 등록하거나 accounts와 deleted에 동시에 넣지 않는다. 삭제 표시는 오래된 기기가 삭제한 계정을 되살리지 않도록 유지한다. Swift 및 Node.js 구현은 [연동 테스트](scripts/interop.mjs)에서 함께 검증한다.

## 운영상 한계

- 초대 방식에서는 복구 키를 가진 기기가 읽기, 수정, 삭제할 수 있다. Apple 보관함은 같은 Apple 계정의 세션도 요구한다. 서버에서 복구 키를 재발급하거나 특정 기기만 차단하는 기능은 없다. 복구 키 유출 시 별도 키와 새 초대로 보관함을 이전하고 영향을 받은 서비스의 OTP도 재등록해야 한다.
- Worker는 인증 토큰과 암호문 크기, 요청 시점 등의 메타데이터를 볼 수 있다. 암호문 내용의 유효성은 클라이언트가 검사한다. 토큰 유출만으로도 데이터 변경과 삭제가 가능하므로 요청 헤더를 로깅하지 않는다.
- 클라이언트는 마지막으로 확인한 버전을 보존해야 과거 버전으로의 회귀를 감지할 수 있다. 최초 연결 기기는 별도의 신뢰 기준이 없다. 삭제한 보관함의 복구 키를 재사용하지 않는다.
- DELETE는 현재 D1 행을 삭제한다. 과거 백업의 즉시 제거를 보장하지 않는다. 동기화는 별도 복구 수단을 대체하지 않는다.
