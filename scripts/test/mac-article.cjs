const sample = "Kıyı boyunca yürüyüş\n\nSabahın ilk ışıkları körfeze vururken iskeleden ayrıldık. " +
  "Yol boyunca küçük koylar, zeytin ağaçları ve taş evler vardı.\n\n";
const article = sample + Array.from({ length: 500 }, (_, i) =>
  "Gün " + (i + 1) + " · İzmir 🐚\nGüneş doğmadan patikaya çıktık. Rüzgâr hafifti, deniz sakindi. " +
  "Tepede durup kıyıyı izledik.\n\n").join("") + "<b>Son</b>";
module.exports = article;
