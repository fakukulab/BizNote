# BizNote Submission Handoff

Use this when archiving and submitting BizNote from a Mac with a non-beta Xcode installation.

## Required Local Setup

- Use current stable Xcode, not `/Applications/Xcode-beta.app`.
- Sign in to Xcode with the Apple Developer account for Team ID `8S2Y83DCGM`.
- Open `BizNote.xcodeproj`.
- Select the `BizNote` scheme.
- Confirm the target bundle identifier is `com.fakuku.biznote`.
- Confirm signing is Automatic and Team is `8S2Y83DCGM`.

## Apple Developer Portal Checks

- App ID `com.fakuku.biznote` exists.
- iCloud capability is enabled for the App ID.
- CloudKit container `iCloud.com.fakuku.biznote` exists.
- The CloudKit container is attached to the App ID.
- CloudKit schema needed by SwiftData has been deployed to Production before review, if the app has already created schema in Development.

## App Store Connect Values

Use `docs/app-store-connect.md` for the App Store Connect listing text, review notes, privacy answers, keywords, and screenshot checklist.

Recommended initial values:

- Version: `1.0`
- Build: `1`
- Category: Business
- Secondary category: Productivity
- Price: Free
- Sign-in required: No
- Encryption: Uses only standard Apple platform encryption, no non-exempt custom encryption
- Tracking: Device ID is declared as used for tracking and the app shows the App Tracking Transparency prompt, following the Google Mobile Ads SDK's own privacy manifest (see docs/app-store-connect.md)

## Validation Before Archive

Run these from the repository root on the submission Mac:

```sh
xcodebuild -project BizNote.xcodeproj -scheme BizNote -configuration Release -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO
```

Then in Xcode:

1. Select `Any iOS Device`.
2. Run `Product > Clean Build Folder`.
3. Run `Product > Archive`.
4. In Organizer, validate the archive before upload.
5. Upload to App Store Connect.

## Manual QA Pass

Before upload, install a Release build on a real device and check:

- App launches cleanly on a fresh install.
- Create, edit, favorite, search, and delete notes.
- Create each built-in note type: work log, meeting minutes, exhibition.
- Create a custom category and custom note template.
- Scan or import a business card image and confirm OCR result can be saved.
- Contacts permission denial and approval flows do not block the app.
- Current-location insertion works after location permission approval.
- Calendar sync works only after enabling the integration.
- Reminder sync works only after enabling the integration.
- Export opens the system share sheet.
- iCloud sync setting is visible and does not crash on launch.

## 명함 사진 iCloud 동기화 실기기 검증

| 기기 | 확인한 버전 |
|---|---|
| iPhone 18 Pro Max | BizNote iOS 2.1.3 (14) |
| iPad mini (A17 Pro) | BizNote iPadOS 2.1.3 (14) |
| Mac | BizNote Desk 1.1.2 (13) |

모바일 기기에는 CloudKit Production으로 서명한 빌드 14를 사용했다. 세 기기의 앱은 같은 iCloud 계정과 `iCloud.com.fakuku.biznote`의 비공개 데이터베이스를 사용했다.

| 테스트 | 결과 |
|---|---|
| iPad에서 `PROD SYNC 14` 스캔 | iPad의 CloudKit 내보내기를 확인했다. Mac에서 명함 상세의 사진 표시를 확인했다. |
| iPhone에서 `PROD SYNC 14` 수신 | 초기에는 기존 저장소에 명함이 없었다. 동일한 iPhone의 별도 진단 저장소에서는 명함과 사진을 가져왔다. 이후 기존 저장소에도 명함과 JPEG가 들어왔고, 진단 설치본을 빌드 14로 되돌린 뒤에도 확인됐다. |
| iPhone에서 새 `SYNC RETEST 14` 스캔 | iPhone의 JPEG 저장과 CloudKit 내보내기를 확인했다. iPad에서 받은 JPEG의 SHA-256 해시가 iPhone 원본과 일치했다. Mac에서는 명함 상세에 사진이 표시됐다. |
| Mac에서 `SYNC RETEST 14` 삭제 | BizNote Desk에서 테스트 명함을 삭제한 뒤 Mac의 명함 목록과 iPhone·iPad 앱 저장소에서 해당 명함이 사라졌다. 모바일 기기의 이미지 파일이 물리적으로 제거됐는지는 확인하지 않았다. |

초기 테스트에는 개발자 설치본과 Production 설치본이 섞여 있었다. 같은 빌드 번호라도 서명 시 선택한 CloudKit 환경에 따라 다른 데이터베이스를 사용한다. Production으로 맞춘 후 iPad에서 Mac으로의 수신이 확인됐다. iPhone의 최초 가져오기 지연은 기존 로컬 동기화 상태에서 재현됐으나 정확한 원인은 확인하지 못했다. 기존 데이터 삭제 없이 수신이 회복됐으며, 진단용 변경은 배포 소스에 포함되지 않았다.

### 재검증 절차

1. iPhone과 iPad에 같은 Production 빌드를 설치하고, 세 기기에서 같은 iCloud 계정 및 앱의 iCloud 동기화 설정을 확인한다.
2. iPhone에서 개인정보가 없는 테스트 이미지를 스캔하고 고유한 이름으로 저장한다. iPad와 BizNote Desk에서 같은 명함을 열어 사진을 확인한다.
3. 검증이 끝나면 BizNote Desk에서 해당 테스트 명함 한 건을 삭제한다. iPhone과 iPad에서도 해당 명함이 사라지는지 확인한다.
4. 수신이 지연되면 소스 기기의 내보내기와 수신 기기의 가져오기 기록을 확인한다. 기기 데이터를 초기화하기 전에 CloudKit 서명 환경과 iCloud 계정이 일치하는지 확인한다.

## Known State From This Mac

- Xcode MCP Debug build succeeded.
- App icon is `1024x1024` and has no alpha channel.
- `PrivacyInfo.xcprivacy` is included as a target resource.
- `PrivacyInfo.xcprivacy` mirrors the Google Mobile Ads SDK's data declarations (Device ID flagged as tracking), the UserDefaults required reason API reason `CA92.1`, and the data types collected by the Google Mobile Ads SDK.
- Local Release `xcodebuild` on this Mac failed because the installed Xcode beta could not load SwiftUI/SwiftData macro implementations. Treat that as an environment issue unless the stable-Xcode build reproduces it.

## Do Not Regenerate Carelessly

`project.yml` is now aligned with the current submission settings. If using XcodeGen on the submission Mac, regenerate only after confirming these values remain:

- `PRODUCT_BUNDLE_IDENTIFIER: com.fakuku.biznote`
- `DEVELOPMENT_TEAM: 8S2Y83DCGM`
- `ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon`
- `PrivacyInfo.xcprivacy` is included in resources
- All permission usage descriptions are present in `BizNote/Info.plist`
