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

## 선택적 동기화

기본값은 로컬 저장이다. Mac과 iOS는 기존 iCloud 경로를 계속 사용한다. 이 앱에서 Apple 키체인이나 CloudKit 계정을 자동으로 가져오지 않는다.

1. 운영자가 [서버 등록 절차](../server/README.md)에 따라 24시간 유효한 일회용 초대 코드를 발급한다.
2. 첫 기기에서 **설정 → UniOTP 보관함 → 새 보관함**에 초대 코드를 입력한다. 이때 로컬 계정을 암호화해 서버에 저장한다. 등록 결과가 불확실하면 **등록 결과 다시 확인**을 누른다.
3. **복구 키 표시**를 눌러 키를 별도로 보관한다. 이 키로 모든 계정의 읽기와 변경이 가능하다. 앱 비밀번호와 서버용 복구 키는 서로 다르다.
4. 계정이 없는 두 번째 기기에서 **기존 보관함 연결**에 복구 키를 입력한다. 두 기기가 같은 보관함을 사용하게 된다.
5. 앱이 열려 있고 잠금이 풀린 동안 4초마다 변경을 확인한다. 로컬 변경은 저장한 직후 전송을 시도한다. 오프라인에서는 로컬 변경을 보관한다. 충돌 시 명시적 삭제를 우선하고 새 계정을 병합한다. 동시에 순서를 바꾼 경우 마지막으로 반영된 재정렬 순서가 우선한다.

서버에는 [UniOTP Sync v1](../server/README.md) 문서를 사용한다. 서버 주소는 Windows와 Android 네이티브 코드의 고정 HTTPS 경로다. 연결 해제는 기기와 서버 양쪽 모두에 계정을 남긴다. 복구 키 없이 서버 보관함을 복구할 수 없다.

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
