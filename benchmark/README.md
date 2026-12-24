# Benchmark

Opens the real app with a year of meals in it, does what a user does and times every action until the result is on the screen.

```bash
npm install --no-save playwright-core && npx playwright-core install chromium
flutter build web --release --no-web-resources-cdn -t benchmark/main.dart
node benchmark/run_web.mjs
```

It takes about 5 minutes. Close other programs first, they change the numbers. The processor is slowed down 4 times to come close to a phone.

`ms` is the median of three rounds. `worstFrame` is the longest frame while it happened, and anything over 16 ms is a stutter. Gemini and Open Food Facts are replaced by local answers.

To take pictures of every screen in light and dark, run

```bash
LOOK=screens node benchmark/run_web.mjs
```
