# zapret KSU — Project Rules

KernelSU module (`module/`) and companion Android app (`app/`) that run zapret (nfqws, nfqws2), an encrypted DNS proxy and a TG WS proxy, controlled from one screen.

## Rules

1. **No comments in code.** Do not write comments of any kind (`#`, `//`, `/* */`, `<!-- -->`, KDoc, etc.) in any source file: Kotlin, Gradle Kotlin DSL, shell scripts, and anything else that is code.
2. **Everything in English**, except localization files. This covers code, identifiers, UI strings, log messages, and documentation. Localization files (e.g. `values-*/strings.xml`) may contain other languages.

## Layout

- `module/` — KernelSU module: `scripts/`, `config/`, `bin/`, `service.sh`, `customize.sh`, `uninstall.sh`, `sepolicy.rule`.
- `app/` — Android app (Gradle, Kotlin). Modules: `app/` (application), `liquidglass-core/`, `liquidglass-compose/`.
- `build-app.sh` — app build script.
- Build outputs (`build/`, `.gradle/`, `.kotlin/`) are not source; do not edit them.

## Git and ignored files

- `.gitignore` is the source of truth for what stays out of the repo. Do not commit anything it lists.
- Never commit signing material or secrets: keystores (`*.jks`, `*.keystore`, `*.p12`), keys (`*.pem`, `*.key`), passwords, tokens, `.env*`, `keystore.properties`, `signing.properties`, `local.properties`.
- Never commit APKs, AABs, `dist/` output, logs, backups (`*.bak`), or temp files.
- Runtime state and downloaded engines are fetched on the device and never committed: `run/`, `module/run/`, `module/zapret1/`, `module/zapret2/`, `module/bin/*` (except `module/bin/README.txt`).
- The Gradle wrapper jar `gradle/wrapper/gradle-wrapper.jar` is the one `.jar` that is tracked.
