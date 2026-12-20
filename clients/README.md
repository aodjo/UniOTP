# UniOTP · Windows와 Android

두 앱은 한국어 화면과 TOTP 로직을 공유한다. Windows에서는 WPF와 WebView2를, Android에서는 Activity와 시스템 WebView를 사용한다. 화면과 QR 판독 코드는 패키지에 포함된다. 처음 로그인하고 보관함을 연결할 때는 인터넷 연결이 필요하다. 연결을 마친 기기는 오프라인에서도 OTP를 사용할 수 있다.

## 미리보기 설치

- 일반 Windows PC에서는 `UniOTP-Windows-x64.exe`를 실행한다. ARM 기반 Windows PC에서는 `UniOTP-Windows-arm64.exe`를 사용한다. .NET 런타임을 포함하며 [Microsoft Edge WebView2 Runtime](https://developer.microsoft.com/microsoft-edge/webview2/)이 필요하다. 실행 파일에는 배포자 서명이 없다.
- Android 9 이상에서는 `UniOTP-Android-preview.apk`를 설치한다. 최신 Android System WebView를 권장한다. 미리보기는 디버깅을 끈 빌드에 로컬 디버그 키로 서명한다. 다른 키로 서명한 앱으로 바로 업데이트할 수 없으므로 정식 배포용으로 쓰지 않는다.
- 첫 실행부터 실제 계정의 유일한 인증 수단을 옮기지 말고, 서비스별 복구 수단을 확보한 뒤 사용한다.

## 계정 관리

**계정 추가**에서 카메라, QR 이미지, `otpauth://totp/` 주소 또는 Base32 키를 사용한다. 시간 기반 코드에 SHA1, SHA256, SHA512를 지원한다. 기기 시계와 등록 서비스의 주기 및 자릿수가 일치해야 한다. HOTP와 여러 계정을 묶은 마이그레이션 QR은 지원하지 않는다.

행을 누르면 코드가 복사된다. Windows에서는 마우스로 끌고 Android에서는 0.3초간 누른 뒤 위아래로 이동한다. 행의 더보기 메뉴에서도 위치를 변경하거나 삭제할 수 있다. 클립보드는 복사 후 30초가 지났을 때 앱이 실행 중이고 접근 권한과 기존 복사 항목이 유지된 경우에만 지운다.

## 기기 저장과 잠금

Windows는 현재 사용자 범위의 [DPAPI](https://learn.microsoft.com/en-us/dotnet/api/system.security.cryptography.protecteddata)로 `%LOCALAPPDATA%\UniOTP\vault.bin`을 보호한다. Android는 [Android Keystore](https://developer.android.com/privacy-and-security/keystore)에 생성한 AES 키로 앱의 백업 제외 영역에 보관함을 암호화해 쓴다. 설정에서 앱 비밀번호를 지정하면 PBKDF2-SHA256으로 파생한 키와 AES-GCM을 추가로 적용한다. 비밀번호를 설정한 앱은 최소화하거나 백그라운드로 보내면 잠긴다.

[WebView2 메시지 처리](https://learn.microsoft.com/en-us/microsoft-edge/webview2/concepts/security)와 [Android의 로컬 콘텐츠 제공 방식](https://developer.android.com/develop/ui/views/layout/webapps/load-local-content)을 참고해 앱에 포함된 파일만 제공한다. 네이티브 브리지는 저장, 읽기, 복사와 고정된 동기화 API 호출만 처리한다. 데이터를 읽거나 복호화할 수 없을 때는 빈 보관함으로 초기화하지 않는다.

## UniOTP 계정으로 연결

### 기존 보관함 이전

1. 기존 보관함이 있는 Mac에서 먼저 앱을 연다. 이미 UniOTP 계정에 연결된 기기는 다시 이전할 필요가 없다. 다른 기기에서 먼저 새 보관함을 만들지 않는다.
2. 회원가입 화면에서 이메일로 받은 인증 번호를 입력하고 비밀번호를 정한다. 가입을 마쳤다면 로그인한다.
3. Mac과 iPhone에서는 로그인하면 기존 보관함 이전이 자동으로 시작된다. 서버는 기존 기기의 세션과 보관함 권한을 확인하고 소유 계정만 바꾼다. 앱은 같은 키로 기존 암호문을 열고 버전을 확인한 뒤 연결 정보를 저장한다.
4. 기존 계정과 순서가 그대로인지 확인한다. 다른 기기에서도 같은 계정으로 로그인한다. 연결이 끊겼다면 같은 계정으로 다시 시도한다. 이전이 끝날 때까지 앱을 삭제하거나 로그아웃하지 않는다.

### 새 기기 연결

- 처음 앱을 열면 로그인하거나 회원가입한다. 보관함을 연결하기 전에는 인증 코드 목록과 계정 추가 화면을 사용할 수 없다. 가입과 비밀번호 재설정, 회원 탈퇴에는 이메일 인증 번호가 필요하다. 일반 로그인에는 앱 안에서 이메일과 비밀번호를 입력한다.
- 기존 보관함이 있으면 승인 요청이 전송된다. 연결된 기기를 열고 양쪽에 표시된 12자리 영숫자가 일치할 때만 승인한다. 요청은 5분간 유효하다. 연결된 기기가 없으면 로그인 후 복구 키를 사용한다. Android와 Windows의 기존 로컬 계정은 병합에 동의한 뒤 추가한다.
- 새 계정은 첫 로그인 시 자동으로 보관함을 만든다. 로그아웃하면 로그인 화면으로 돌아간다. 복구 키는 별도로 보관한다. 비밀번호를 재설정하면 기존 로그인 세션이 종료되며 보관함과 OTP는 유지된다. 서버는 보관함 복구 키를 재발급할 수 없다.
- **로그인 기기 관리**에서 다른 세션을 종료할 수 있다. 해당 기기에 이미 저장된 OTP는 지워지지 않는다. 로그인 세션은 30일 후 만료된다.
- Mac과 iPhone에 이전 버전의 인증 코드가 남아 있으면 처음 연결하는 UniOTP 계정에 자동으로 병합되므로 로그인 전에 이메일을 확인한다. 기존 보관함은 기기 승인이나 복구 키로 연 후에 병합한다. 원본 목록은 보존하고 이미 보관함에 있거나 삭제한 항목은 다시 추가하지 않는다. 로그아웃 후 다른 계정으로 로그인해도 원본 목록을 다시 가져오지 않는다. 새 동기화에는 [UniOTP Sync](../server/README.md)를 사용한다. CloudKit 전송은 중단되며 기존 iCloud 키체인 항목은 삭제하지 않는다.

## 소스에서 빌드

저장소의 `clients`에서 Node.js 24와 npm으로 공통 번들을 먼저 만든다. 기존 Apple 앱 아이콘도 이 단계에서 패키징한다.

```sh
npm ci
npm run build
```

Windows 실행 파일은 .NET 10 SDK로 macOS에서도 교차 빌드할 수 있다. 아래 명령을 각 대상에 대해 실행한다.

```sh
for arch in x64 arm64; do
  dotnet publish windows/UniOTP.csproj -c Release -r win-$arch --self-contained true \
    -p:PublishSingleFile=true -p:IncludeAllContentForSelfExtract=true \
    -p:EnableCompressionInSingleFile=true -p:DebugType=None -o windows/bin/portable-$arch
done
```

Android는 JDK 17과 Android SDK 36을 사용한다. `JAVA_HOME`과 `ANDROID_HOME`을 지정한다.

```sh
cd android
./gradlew :app:assemblePreview
```

생성된 파일은 `windows/bin/portable-*/UniOTP.exe`와 `android/app/build/outputs/apk/preview/app-preview.apk`에 있다. 정식 Android 배포에는 별도의 릴리스 서명 설정이 필요하다.

### Google Play용 Android App Bundle

공통 번들을 만든 뒤 `clients/android`에서 다음 명령을 실행한다.

```sh
./gradlew :app:bundlePlay :app:lintPlay
```

`app/build/outputs/bundle/play/app-play.aab`는 서명 전 파일이다. 업로드 키로 `jarsigner` 서명을 하고 `jarsigner -verify`와 `bundletool validate`로 확인한다. 키와 비밀번호는 저장소에 넣지 않는다. GitHub APK와 상호 업데이트하려면 Play에서 배포하는 APK의 앱 서명 인증서와 GitHub APK의 인증서가 일치해야 한다.

Play 빌드의 업데이트 확인 버튼은 Google Play를 연다. 직접 배포하는 APK는 GitHub Releases에서 업데이트를 확인한다.
