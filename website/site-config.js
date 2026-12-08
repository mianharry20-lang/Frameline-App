// Bildfang website settings: change these, nothing else needs editing.
// The values below are samples; put your own number, email and form address before going live.
window.BILDFANG_SITE = {
  // WhatsApp number in international format, digits only (e.g. 923001234567). Orders, support and
  // feedback open a ready-written WhatsApp message to this number.
  whatsapp: "923000000000",
  // Email shown for support. Leave "" to hide it.
  email: "support@example.com",
  // Optional: a form service URL (e.g. Formspree, Getform, Basin) that receives orders, support
  // requests and feedback as JSON. When set, forms are sent there and WhatsApp is the backup.
  formEndpoint: "",
  // PayPal: the email address (or merchant ID) of your PayPal account. When set, US $ orders go straight
  // to PayPal checkout, and PayPal emails you each payment with the customer's Computer ID in it.
  // Leave "" to take orders by WhatsApp / email instead.
  paypal: "",
  // How Pakistani customers pay (PayPal does not take rupees). Shown in the order window.
  localPayment: "bank transfer, JazzCash or Easypaisa",
  // Prices (one-time). "standard" = 1 computer, "studio" = 2 computers, Mac and/or Windows.
  prices: {
    USD: { standard: 89, studio: 149, symbol: "$" },
    PKR: { standard: 12999, studio: 19999, symbol: "Rs " },
  },
  // "Continue with Google" in the order window: a Google OAuth Web client ID (console.cloud.google.com →
  // APIs & Services → Credentials → OAuth client ID → Web application; add your website address under
  // "Authorised JavaScript origins"). It only fills in the buyer's name and email. Leave "" to hide the button.
  googleClientId: "",
  // "Continue with Apple": needs an Apple Developer account. clientId = your Services ID, redirectURI = your
  // website address (both registered at developer.apple.com → Identifiers → Services IDs). Leave "" to hide it.
  apple: { clientId: "", redirectURI: "" },
  // The free 7-day trial downloads (your Google Drive / release links). Leave "" to ask by WhatsApp.
  downloads: { mac: "https://github.com/mianharry20-lang/Frameline-App/releases/download/mac-latest-intel/Bildfang-mac.zip", windows: "https://github.com/mianharry20-lang/Frameline-App/releases/download/windows-latest/Bildfang-Setup.exe" },
  version: "1.7",
};
