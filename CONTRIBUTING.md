# Contributing

Found a bug or have an idea? [Open an issue](https://github.com/Nikityyy/kalorat/issues). For a bug, tell me your phone, its system version and the Kalorat version at the bottom of the settings.

## Pull requests

Small ones get merged fastest. Before you open one, run

```bash
flutter analyze
flutter test
```

- **Texts:** every text is in `lib/l10n/app_de.arb` and `lib/l10n/app_en.arb`. Add both languages, then run `flutter gen-l10n`.
- **Speed:** if you touch the camera, photos or a list, run the [benchmark](benchmark) before and after.
- **Tests:** test what can break. A test that only repeats the code gets removed.
- **Commits:** `type: what changed`, for example `fix: torch stays on after a scan`. Types are `feat`, `fix`, `perf`, `refactor`, `test`, `docs` and `chore`.
