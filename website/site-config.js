// Frameline website settings: change these, nothing else needs editing.
// The values below are samples; put your own number, email and form address before going live.
window.FRAMELINE_SITE = {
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
  // Where the download buttons go (your Google Drive / release links). Leave "" to ask by WhatsApp.
  downloads: { mac: "", windows: "" },
  version: "1.6",
};
