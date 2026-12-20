# UniOTP · Windows와 Android

두 앱은 한국어 화면과 TOTP 로직을 공유한다. Windows에서는 WPF와 WebView2를, Android에서는 Activity와 시스템 WebView를 사용한다. 화면과 QR 판독 코드는 패키지에 포함된다. 계정을 등록하고 코드를 생성할 때 인터넷 연결은 필요 없다.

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

## Apple 계정으로 연결

기본값은 기존 기기 저장 방식이다. Mac과 iOS에서 원래 iCloud 목록을 그대로 쓰려면 연결하지 않아도 된다.

1. 기존 계정이 있는 Mac 또는 iPhone의 **설정 → UniOTP 보관함**에서 **Apple로 로그인**을 누른다.
2. 첫 기기는 **기존 계정 복사** 또는 **빈 보관함 만들기**를 선택한다. 복사할 계정의 비밀 키가 하나라도 누락되면 복사를 중단한다. 기존 iCloud 데이터는 변경하지 않는다. 만든 다음에는 복구 키를 별도로 보관한다.
3. 다른 기기에서도 같은 Apple 계정으로 로그인한다. Windows와 Android는 시스템 브라우저에서 로그인하고 표시되는 8자리 일회용 번호를 로그인 요청을 시작했던 앱에 입력한다. 브라우저를 열기 전 앱에 비밀번호를 설정한 경우 돌아와 앱 잠금을 먼저 해제한다.
4. 새 기기에서 **기기 승인 요청**을 누르고, 연결된 기기에서 **다른 기기 연결 요청 확인**을 누른다. 양쪽의 12자리 영숫자가 모두 일치하고 본인이 요청한 경우에만 승인한다. 새 기기에서 승인 화면을 닫지 않는다. 5분이 지나면 다시 요청한다. 기존 기기를 쓸 수 없을 때는 같은 Apple 계정으로 인증한 후 복구 키로 연결할 수 있다.
5. 기기에서 목록을 수정하면 로컬에 먼저 저장하고 전송한다. 화면이 열려 있는 동안 3~4초 간격으로 변경 사항을 확인한다. 세션은 30일간 유효하고 만료되면 Apple 로그인을 다시 진행한다. 같은 기기에 보관함 키가 남아 있으면 기기 승인을 반복하지 않는다.

Apple 앱은 연결 중 새 목록만 사용한다. 기존 iCloud 목록에서 나중에 추가로 가져오려면 **iCloud 목록에서 추가로 가져오기**를 선택한다. 이미 포함되거나 삭제된 UUID는 건너뛴다. 연결을 해제하면 원래 iCloud 목록과 키체인이 다시 표시된다. 동기화 보관함 변경은 원래 iCloud 목록으로 역전송하지 않는다.

Windows와 Android에 로컬 계정이 있다면 기존 보관함에 병합하는 데 명시적으로 동의해야 한다. 연결 해제 시 기기와 서버에 계정이 남는다. 이전 초대 코드 보관함은 Apple 연결과 분리되어 있다. 기존 방식을 계속 쓰려면 **기존 초대 코드 방식**을 펼친다. Apple 보관함으로 옮기려면 이전 보관함의 복구 키를 보관한 후 연결을 해제하고 Apple로 로그인한다.

서버에는 [UniOTP Sync v1](../server/README.md) 암호문을 저장한다. Apple 로그인용 개인 키, Apple 계정의 비밀번호, 기기에서 생성하는 복구 키의 용도는 서로 다르다. 기존 기기와 복구 키를 모두 잃으면 Apple 로그인만으로는 복호화할 수 없다.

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
