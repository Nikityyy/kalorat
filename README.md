<div align="center">

<img src="landing/assets/lp/icon-512.png" width="88" alt="">

# Kalorat

**You take a photo. Kalorat counts.**<br>
A calorie tracker for Android, iPhone and the browser. Free and open source, without an account.

[**Download**](#install) · [Website](https://nikitaberger.com/kalorat/) · [Releases](https://github.com/Nikityyy/kalorat/releases) · [Privacy](#privacy)

<img src="docs/images/demo.webp" width="820" alt="Someone photographs a tofu bowl and adds the note: Tofu fried in a teaspoon of oil. Kalorat finds the tofu, oil, eggs and vegetables, estimates 371 kcal and logs the meal.">

</div>

## Install

| Your device | Download |
| :-- | :-- |
| **Android**, from version 8 | [**app-release.apk**](https://github.com/Nikityyy/kalorat/releases/latest/download/app-release.apk) |
| **iPhone**, from iOS 15.5 | [**kalorat.ipa**](https://github.com/Nikityyy/kalorat/releases/latest/download/kalorat.ipa), see below |
| **Browser** | Open [nikitaberger.com/kalorat/app](https://nikitaberger.com/kalorat/app/) and add it to your home screen |

Kalorat asks for a Gemini API key when you start it. Create one for free at [ai.dev](https://ai.dev) and paste it in. The free tier is enough for a normal day of eating.

- **Android:** your phone asks if your browser may install apps. Allow it once.
- **iPhone:** Kalorat isn't in the App Store, because that costs 99 dollars a year. You sign it with your own free Apple ID. [This page](docs/iphone.md) shows how. You don't need a Mac.

## Your day at a glance

Every meal shows its calories, protein, carbs and fat, and what's on the plate with its weight.
Change a number or a portion and the rest follows. If you logged something by accident, tap **Undo**.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/app-dark.webp">
  <img src="docs/images/app-light.webp" alt="Three screens of the app: the day with its calories and meals, a salmon bowl with 614 kcal, and the week with the weight curve">
</picture>

## What else it does

| Feature | What you do with it |
| :-- | :-- |
| **Barcodes** | Point the camera at a package. The values come from [Open Food Facts](https://world.openfoodfacts.org). |
| **Type it** | Write "2 eggs, a slice of toast with butter" or search for a product. |
| **Leftovers** | Photograph what you left on the plate. Kalorat subtracts it. |
| **Offline** | Take the photo now. Kalorat reads it when you're back online. |
| **Weight** | Log your weight. After a while Kalorat works out how much you burn. |
| **Health apps** | Your meals and your weight go to Apple Health or Health Connect. |
| **Widget** | See the calories you have left on your home screen. |
| **Reminders** | Your phone tells you when it's time to log a meal or your weight. |
| **Sync** | Sign in with Google to use Kalorat on several devices. |
| **Backup** | Save everything as a file and load it again. |

The app speaks English and German.

## How good are the estimates?

I tested Kalorat with 30 weighed meals from Google's [Nutrition5k](https://github.com/google-research-datasets/Nutrition5k).
It was off by 131 kcal per meal on average. Oil and sauces are hard to see on a photo, so add a note
when you know them.

## Privacy

Your meals, photos and weight are stored on your device. There are no ads and no tracking. These are the
connections the app makes:

| Connection | When | What it gets |
| :-- | :-- | :-- |
| Google Gemini | You analyse a meal | The photos and your note, with your own key |
| Open Food Facts | You scan a barcode or search for a product | The number or your search |
| google.com | The app checks if you're online | Nothing about you |
| Supabase | Only if you sign in | Your profile, meals and weight, without photos and your key |

## For developers

Kalorat is written in [Flutter](https://docs.flutter.dev/get-started/install).

```sh
git clone https://github.com/Nikityyy/kalorat.git
cd kalorat
flutter pub get
flutter run
```

Sign-in and sync use my Supabase project. For your own, run [supabase/schema.sql](supabase/schema.sql) in its SQL editor and change the URL and key in [lib/main.dart](lib/main.dart). For the login on iPhones, add `kalorat://login` to its redirect URLs.

| Folder | What's in it |
| :-- | :-- |
| `lib/screens` | One file or folder per screen |
| `lib/widgets` | Widgets that several screens use |
| `lib/providers` | The app's state |
| `lib/services` | Database, photos, Gemini, barcodes, sync, health, reminders |
| `lib/utils` | Calculations and small helpers |
| `ios/KaloratWidget` | The iPhone widget |
| `benchmark` | Measures how long every action in the app takes |
| `landing` | The website |

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to change something. Bugs and ideas go into the
[issues](https://github.com/Nikityyy/kalorat/issues).

## Licence

[MIT](LICENSE), made by [Nikita Berger](https://nikitaberger.com). The fonts have their own licence, the
[SIL Open Font License](assets/fonts). Nutrition values come from the USDA National Nutrient Database
and Open Food Facts. The food photos are by [Eiliv Aceron](https://unsplash.com/photos/a-bowl-of-cereal-with-milk-and-fruit-NI8MeJiAN3I),
[Louis Hansel](https://unsplash.com/photos/cooked-food-phEaeqe555M) and [Anh Nguyen](https://unsplash.com/photos/vegetable-and-meat-on-bowl-kcA-c3f_3FE) on Unsplash.
