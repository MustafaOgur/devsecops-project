// Mutation testing (https://stryker-mutator.io)
// Koda küçük hatalar eklenir ve her biri için testler çalıştırılır;
// testlerin hatayı yakalayıp yakalamadığı ölçülür.
// Çalıştırma: npx stryker run

/** @type {import('@stryker-mutator/api/core').PartialStrykerOptions} */
export default {
  testRunner: "vitest",
  // Uygulama kodu; testler, giriş noktası ve test ayarları hariç
  mutate: [
    "src/**/*.{js,jsx}",
    "!src/**/*.test.{js,jsx}",
    "!src/main.jsx",
    "!src/test-setup.js",
  ],
  // Her mutant için sadece o satırı çalıştıran testler koşulur; süre kısalır
  coverageAnalysis: "perTest",
  reporters: ["clear-text", "progress", "html"],
  htmlReporter: { fileName: "reports/mutation/index.html" },
  // break: skor bu değerin altındaysa komut hata koduyla biter ve build kırılır.
  // high ve low sadece rapordaki renkleri belirler.
  thresholds: { high: 95, low: 90, break: 90 },
};
