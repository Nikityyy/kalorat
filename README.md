<p align="center">
  <img src="assets/kalorat-textlogo.webp#gh-light-mode-only" alt="Kalorat" width="320">
  <img src="assets/kalorat-textlogo-dark.webp#gh-dark-mode-only" alt="Kalorat" width="320">
</p>

Take a photo of your meal and Kalorat tells you what's in it: the parts, their weight, calories, protein, carbs and fat. It's free. You bring your own Google Gemini API key, and the free tier is enough for a normal day of eating.

<p align="center">
  <img src="landing/assets/lp/screens/en/camera.webp" alt="Camera" width="24%">
  <img src="landing/assets/lp/screens/en/analysing.webp" alt="Analysing a meal" width="24%">
  <img src="landing/assets/lp/screens/en/result.webp" alt="The result" width="24%">
</p>

## Install

- **Android:** download the [latest APK](https://github.com/Nikityyy/kalorat/releases/latest/download/app-release.apk).
- **iPhone:** see [docs/iphone.md](docs/iphone.md). You don't need a Mac or a paid developer account.
- **Browser:** open [nikitaberger.com/kalorat/app](https://nikitaberger.com/kalorat/app/) and add it to your home screen.

You get the API key at [ai.dev](https://ai.dev).

## What it does

- Reads meals from photos. You can add a note, and leftovers are subtracted.
- Scans barcodes and looks products up in [Open Food Facts](https://world.openfoodfacts.org).
- Logs a meal you only describe in words.
- Queues meals while you're offline and analyses them later.
- Tracks your weight and estimates how much you burn from it.
- Writes meals and weight to Apple Health or Health Connect.
- Syncs between devices if you sign in. Photos stay on the device.
- Speaks German and English.

## Build it yourself

You need [Flutter](https://docs.flutter.dev/get-started/install) (stable).

```bash
git clone https://github.com/Nikityyy/kalorat.git
cd kalorat
flutter pub get
flutter run
```

The app talks to my Supabase project for sign-in and sync. For your own, run [supabase/schema.sql](supabase/schema.sql) in its SQL editor and change the URL and key in [lib/main.dart](lib/main.dart). For the login on iPhones, add `kalorat://login` to its redirect URLs.

## Find your way around

| Folder | What's in it |
|---|---|
| `lib/screens` | One file or folder per screen |
| `lib/widgets` | Widgets that several screens use |
| `lib/providers` | The app's state |
| `lib/services` | Database, photos, Gemini, barcodes, sync, health, reminders |
| `lib/utils` | Calculations and small helpers |
| `ios/KaloratWidget` | The iPhone widget |
| `benchmark` | Measures how long every action in the app takes |
| `landing` | The website |

Want to change something? See [CONTRIBUTING.md](CONTRIBUTING.md).

## License

[MIT](LICENSE). The fonts have their own licence, the [SIL Open Font License](assets/fonts). Nutrition values come from the USDA National Nutrient Database and Open Food Facts.
