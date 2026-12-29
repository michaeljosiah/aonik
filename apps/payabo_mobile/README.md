# Payabo Mobile (Flutter)

Flutter mobile client for Payabo, built from the design source in `apps/website/mobile`.

The separate [Payabo Desktop preview](docs/desktop/README.md) uses this project's Flutter theme and assets. Start it with `flutter run -d windows -t lib/main_desktop.dart` for offline GBP accounts, statement reconciliation, budgets and recovery. Run `.\tool\build_desktop.ps1` to package the Windows app and its opt-in read-only MCP host. Bank feeds are optional.

M5.7 adds Insights, Bills & income, Forecast and Net worth. See [the local tool reference](docs/desktop/agent-tools.md) and the [private owner guide](docs/desktop/starling-owner.md). Keep the owner build separate from the desktop release.

## Phase 1 Status

- Foundation scaffold created
- App architecture folders created
- Core dependencies added
- Environment config with mock mode created

## Prerequisites

- Flutter SDK (stable)
- Dart SDK (bundled with Flutter)

## Install Dependencies

```bash
flutter pub get
```

## Run In Mock Mode

```bash
flutter run \
  --dart-define=APP_ENV=dev \
  --dart-define=USE_MOCKS=true \
  --dart-define=API_BASE_URL=https://api.dev.payabo.local \
  --dart-define=PAYABO_TENANT_ID=<tenant-guid>
```

## Run Against Aonik API (Login + Registration)

```bash
flutter run \
  --dart-define=APP_ENV=dev \
  --dart-define=USE_MOCKS=false \
  --dart-define=API_BASE_URL=https://aonik-dev-api.delightfulisland-9fd7c1e7.uksouth.azurecontainerapps.io \
  --dart-define=PAYABO_TENANT_ID=<same value as apps/Payabo/.env VITE_PAYABO_TENANT_ID> \
  --dart-define=AUTH0_CLIENT_ID=Xw3xY2u7FhoLcdc1VjfS0J7Zz6o0jN3R
```

This is the default runtime behavior when `USE_MOCKS` is not supplied.

## Run Android With Native Plaid Link

```bash
flutter run \
  --dart-define=APP_ENV=dev \
  --dart-define=USE_MOCKS=false \
  --dart-define=API_BASE_URL=https://aonik-dev-api.delightfulisland-9fd7c1e7.uksouth.azurecontainerapps.io \
  --dart-define=PAYABO_TENANT_ID=<same value as apps/Payabo/.env VITE_PAYABO_TENANT_ID> \
  --dart-define=AUTH0_CLIENT_ID=Xw3xY2u7FhoLcdc1VjfS0J7Zz6o0jN3R \
  --dart-define=ACCOUNT_LINK_USE_NATIVE_LAUNCHER=true \
  --dart-define=ACCOUNT_LINK_ANDROID_PACKAGE_NAME=com.payabo.mobile
```

To use the real Plaid Sandbox API instead of the simulated backend adapter, also set the API configuration keys:

```json
{
  "Finance": {
    "PersonalFinance": {
      "Plaid": {
        "UseRealPlaidApi": true,
        "BaseUrl": "https://sandbox.plaid.com",
        "ClientId": "<plaid-client-id>",
        "Secret": "<plaid-sandbox-secret>"
      }
    }
  }
}
```

## Run In Staging Mode

```bash
flutter run \
  --dart-define=APP_ENV=staging \
  --dart-define=USE_MOCKS=true \
  --dart-define=API_BASE_URL=https://api.staging.payabo.app \
  --dart-define=PAYABO_TENANT_ID=<tenant-guid>
```

## Run In Production Mode

```bash
flutter run \
  --dart-define=APP_ENV=prod \
  --dart-define=USE_MOCKS=false \
  --dart-define=API_BASE_URL=https://api.payabo.app \
  --dart-define=PAYABO_TENANT_ID=<tenant-guid>
```

## Folder Structure

```text
lib/
  app/
    environment/
    router/
  features/
  data/
  mock/
  shared/
```

## Notes

- App launch performs a basic API startup check against `/health` before proceeding from splash.
- `PAYABO_TENANT_ID` is required when `USE_MOCKS=false`.
- `AUTH0_CLIENT_ID` defaults to `Xw3xY2u7FhoLcdc1VjfS0J7Zz6o0jN3R` and can be overridden via dart-define.
- Native Plaid mobile support is currently Android-only.
- Android package/application id is `com.payabo.mobile` and should be registered in the Plaid Dashboard as an allowed Android package name.
- `ACCOUNT_LINK_ANDROID_PACKAGE_NAME` defaults to `com.payabo.mobile` and can be overridden via dart-define for non-standard builds.
- `ACCOUNT_LINK_REDIRECT_URI` is reserved for future iOS/web OAuth handling and defaults to empty in the current Android-only flow.
- Android emulator automatically maps `localhost` API host to `10.0.2.2` for local development.
- Auth calls use `/auth/token`, `/v1/registrations/individual`, `/identity/password/forgot`, and `/identity/userinfo`.
- Profile calls use `/profiles/customers/me`, `/profiles/customers/me/email`, and `/profiles/customers/me/password`.
- Dashboard, catalog, orders, and payments continue using mock repositories for now.
