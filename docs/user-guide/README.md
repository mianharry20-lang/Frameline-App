# Bildfang — User Guide

> 📸 **Bildfang** Mac aur Windows ke liye photo editor hai (7 din free trial, phir ek dafa payment). Isme photos rakho, AI se best shots chuno, edit karo aur export karo. Koi subscription nahi, koi monthly bill nahi.

**Version:** 1.5  ·  **Zaroorat:** macOS 14 Sonoma ya naya  ·  Apple silicon (M1–M4) aur Intel dono Macs pe chalta hai

---

## 📑 Is guide mein

1. Install karna (5 steps)
2. Pehli dafa kholna: library ki jagah chunna
3. Library: photos import, rating, flags, collections
4. AI Cull: best photos khud chunna
5. Develop: photo edit karna
6. Presets, Copy/Paste aur Sync
7. Edit with Claude
8. Export
9. Keyboard shortcuts
10. Naya version install karna
11. Do Macs aur Google Drive
12. Masle aur unka hal (FAQ)

---

## 1. Install karna (5 steps)

> ⏱️ Kul waqt: lagbhag 2 minute. Step 4 sirf pehli dafa karna hai.

### Step 1 — Google Drive se download

1. Google Drive mein **Bildfang (Mac app)** wala folder kholo.
2. **Bildfang-mac.zip** pe right click karo.
3. **Download** dabao. File aap ke **Downloads** folder mein aa jayegi.

![Google Drive se download](images/install-1-download.jpg)

### Step 2 — Zip kholna

1. Finder mein **Downloads** kholo.
2. **Bildfang-mac.zip** pe double click karo.
3. Saath hi **Bildfang** app ban jayegi.

> 💡 Safari kabhi kabhi zip khud hi khol deti hai. Agar Downloads mein Bildfang app pehle se pari ho to ye step chhor do.

![Zip pe double click](images/install-2-unzip.jpg)

### Step 3 — Applications mein daalna

1. **Bildfang** app ko pakar kar left side pe **Applications** pe drag karo aur chhor do.
2. Bas, app install ho gayi.

![Applications mein drag](images/install-3-drag.jpg)

### Step 4 — Mac ka block hatana (sirf pehli dafa)

Bildfang Apple ke paid program se "notarize" nahi hui. Is liye Mac internet se aayi hui is app ko pehli dafa rokta hai. Ek line se ye rok hat jati hai:

1. Keyboard pe **⌘ Command + Space** dabao.
2. **Terminal** likho aur **Return (Enter)** dabao.

![Spotlight mein Terminal](images/install-4-spotlight.jpg)

3. Ye line copy karo, Terminal mein paste karo (**⌘ V**) aur **Return** dabao:

```
xattr -dr com.apple.quarantine /Applications/Bildfang.app
```

![Terminal mein line](images/install-4-terminal.jpg)

4. Kuch bhi likha hua nahi aayega. Iska matlab kaam ho gaya. Terminal band kar do (**⌘ Q**).

![Done](images/install-4-done.jpg)

> ✅ Ab Mac Bildfang ko kabhi nahi rokega. Ye line sirf **naya version** install karne ke baad dobara chalani hai.

> 🔐 **Terminal nahi chalana?** Doosra tareeqa:
> 1. Bildfang pe double click karo. Mac kahega "Bildfang Not Opened". **Done** dabao.
> 2. **System Settings → Privacy & Security** kholo.
> 3. Neeche scroll karo. "Bildfang was blocked…" ke saath **Open Anyway** dabao.
> 4. Dobara **Open Anyway** dabao aur password ya Touch ID do.

### Step 5 — Bildfang kholna

1. **Applications** mein **Bildfang** pe double click karo.
2. App khul jayegi. Agla hissa (library ki jagah) dekho.

---

## 2. Pehli dafa kholna: library ki jagah chunna

Pehli dafa Bildfang poochta hai ke aap ki **library** (photos + edits) kahan rakhni hai:

| Option | Kab chunein |
|---|---|
| **Google Drive (recommended)** | Agar aap ke Mac pe *Google Drive for desktop* installed aur signed in hai. Library **My Drive/Bildfang** mein banti hai, backup hota rehta hai aur doosre Mac pe bhi wahi photos milti hain. |
| **Pictures folder on this Mac** | Sirf ek Mac pe kaam karna hai. Library **~/Pictures/Bildfang** mein banti hai. |
| **Choose another folder…** | Koi external drive ya apna folder. |

![Library ki jagah](images/install-5-library.jpg)

> 💡 **Google Drive wala option nahi dikh raha?** Pehle google.com/drive/download se *Google Drive for desktop* install karo aur sign in karo. Phir Bildfang mein **File → Change Library Location…** se Google Drive chuno.

> 🛡️ Aap ki **original photos kabhi nahi badalti**. Bildfang unki copy library ke *Originals* folder mein rakhta hai, aur edits alag save hote hain.

---

## 3. Library: photos rakhna aur chunna

Upar **Library** tab (ya **G** key).

![Library](images/app-library.jpg)

### Photos import karna
- **Import** button dabao (**⇧⌘I**), ya photos/folder seedha window mein drag karo.
- JPEG, HEIC, PNG, TIFF aur camera ki **RAW** files chalti hain.

### Rating, flags aur colour labels
| Kaam | Key |
|---|---|
| 0 se 5 stars | **0 – 5** |
| Pick (pasand) | **P** |
| Reject | **X** |
| Flag hatana | **U** |
| Red / Yellow / Green / Blue label | **6 / 7 / 8 / 9** |

> 💡 Keys poori selection pe lagti hain. **⌘A** se sab chuno, phir ek key dabao.

### Left panel
- **Catalog:** All Photographs, Picks, Edited, Previous Import, RAW Files, Virtual Copies.
- **AI:** *Cull Photos…* aur *Edit with Claude…*
- **Collections:** photos chuno, **+ New Collection (with selected)** dabao (jaise "Mehndi", "Baraat").
- **Keywords:** photos ko tags do aur unse dhoondo.
- **Library Folder:** *Show in Finder* aur *Change Location…*

### Upar wali filter bar
- **Search:** naam, camera ya lens se dhoondo.
- **Rating ≥** stars aur **colour dots** se filter.
- **Survey (N):** chuni hui photos ek saath bari dikhti hain. Compare karke best rakho.
- Slider se thumbnails bare/chhote (**+ / −**).

![Survey](images/app-survey-dark.jpg)

### Right click menu
Kisi photo pe right click karo: *Edit in Develop, Compare in Survey, Auto Tone, AI Cull Selected…, Create Virtual Copy, Show in Finder, Export…, Remove…*

---

## 4. AI Cull: best photos khud chunna

> 🤖 Ye AI aap ke **Mac pe hi** chalta hai (Apple Vision). Internet nahi chahiye, koi kharcha nahi, koi limit nahi.

1. Library mein **Cull Photos…** dabao (**⇧⌘K**).
2. Chuno: *All photos in view* ya *Selected photos*.
3. Jo cheezein chahiye wo on rakho:
   - ✅ **Pick:** har milti-julti photos ke group ki best photo; doosri sharp, achhi exposure aur khuli aankhon wali photos
   - ❌ **Reject:** blurry ya hili hui photos, band aankhein, groups ki duplicates, bohot dark ya bohot bright photos
4. **Cull** dabao.

![AI Cull](images/feature-cull.jpg)

**Result:**
- Har photo pe badge aata hai, jaise **★ Best**, **Blurry**, **Eyes closed**, **Duplicate**.
- Picks aur Rejects ke flags khud lag jaate hain. Left panel mein **Picks** se sirf achhi photos dekho.
- **Review Groups in Survey** se milti-julti photos ke groups ek ek karke check karo.

> 💡 AI ke faisle aakhri nahi. Koi bhi flag **P / X / U** se badal sakte ho, ya right click → *Clear AI Cull Results*.

---

## 5. Develop: photo edit karna

Photo pe double click karo, ya **D** dabao.

![Develop](images/app-develop.jpg)

### Right side ke panels
| Panel | Kya karta hai |
|---|---|
| **Basic** | Colour / B&W, White Balance (Temp, Tint, picker **W**), Exposure, Contrast, Highlights, Shadows, Whites, Blacks, Texture, Clarity, Dehaze, Vibrance, Saturation. **Auto** button bhi (**⌘U**). |
| **Tone Curve** | Curve se contrast aur colour ka control |
| **Colour Mixer / B&W** | Har rang ka Hue, Saturation aur Luminance alag |
| **Colour Grading** | Shadows, Midtones aur Highlights mein rang |
| **Detail** | Sharpening aur Noise Reduction |
| **Lens Corrections** | Lens ki kamiyan theek karna |
| **Transform** | Seedha karna, perspective |
| **Effects** | Vignette, Grain, **Glow** aur **Starburst** (lights pe chamakte sitare) |
| **Calibration** | Camera ke rangon ki fine tuning |

> 💡 Har panel ke saath on/off switch hai. Usse us panel ka asar band karke farq dekho.

![Sliders live](images/feature-sliders.jpg)

### Tools (histogram ke neeche)
- **Crop & Straighten (R):** aspect ratio chuno, kono ko kheencho, **Return** se apply.
- **Spot Removal (Q):** daagh ya cheez pe click karo, khud saaf ho jati hai. Brush size **[ ]**.
- **Masks (M):** sirf ek hissa edit karo:
  - **AI Subject**, **People** aur **Sky**: khud select
  - Radial, Linear, Brush
  - Luminance range aur Colour range
  - **O** se mask ka overlay dikhao
- **White Balance picker (W):** kisi safed/grey jagah pe click karo.

![Effects: Starburst](images/app-effects.jpg)

### Before / After
- **\\** dabao: poori photo before ↔ after.
- **Y** dabao: beech mein line wala split view.

![Before / After](images/feature-before-after.jpg)

### Aur cheezein
- **History:** har qadam ki list. Kisi bhi pichle qadam pe click karo. **⌘Z / ⇧⌘Z** se undo/redo.
- **Snapshots:** kisi bhi stage ko naam se save karo.
- **Virtual Copy (⌘'):** ek hi photo ke do alag edits.
- **Zoom:** **Z** ya **Space** se 100% / fit.
- **Clipping warning (J):** jo hissa bilkul kala ya safed ho gaya hai wo dikhata hai.
- **Tab:** right panel chhupao. **⇧Tab:** saare panels chhupao.
- **Reset (⇧⌘R):** saari settings wapas zero.

---

## 6. Presets, Copy/Paste aur Sync

### Built-in presets (left panel → Presets)
| Folder | Presets |
|---|---|
| **Wedding** | Clean & Bright, Airy Pastel, Golden Hour Glow, Timeless Film |
| **Moody** | Moody Matte, Cinematic Teal & Orange, Dark Romance |
| **Black & White** | Classic Mono, High-Contrast Mono, Soft Silver |
| **Colour** | Vivid Landscape, Faded Vintage, Cool Urban |
| **Portrait** | Soft Skin, Warm Studio |
| **Effects** | Dreamy Glow, Night Lights Starburst |
| **Detail** | Crisp Detail, Low-Light Clean-Up |

- Preset pe mouse le jao: photo pe preview dikhta hai. Click karo: lag jata hai.
- **Apna preset (⇧⌘N):** apni edit ko preset bana lo.

### Ek edit, poori shoot pe
| Kaam | Shortcut |
|---|---|
| Settings copy | **⇧⌘C** (chuno kaunse panels) |
| Paste | **⇧⌘V** |
| Pichli photo wali settings | **⌥⌘V** |
| **Sync** (chuni hui saari photos pe) | **⇧⌘S** |

> 💡 **Tareeqa:** ek photo achhi tarah edit karo. Neeche filmstrip mein baqi photos **⇧ click** se select karo. **Sync…** dabao. Poori shoot ka look ek jaisa ho jayega.

---

## 7. Edit with Claude

Claude app mein likh kar Bildfang ki photos edit karwao: *"Isay warm golden look do, skin natural rahe."*

![Edit with Claude](images/feature-claude.jpg)

**Ek dafa ka setup:**
1. Mac ke liye **Claude app** install karo (claude.ai/download) aur sign in karo.
2. Bildfang mein **File → Connect to Claude…** (ya Library mein *Edit with Claude…*) → **Connect**.
3. Claude ko poori tarah band karo (**⌘Q**) aur dobara kholo.
4. Nayi chat mein likho, jaise: *"Look at the photo open in Bildfang and make it warmer and brighter."*

> 💡 Ye aap ke apne Claude plan se chalta hai. Bildfang khula hona chahiye.

![Claude se edit](images/app-claude-edit.jpg)

---

## 8. Export

1. Photos chuno (ya Develop mein khuli photo).
2. **Export** dabao (**⇧⌘E**).
3. Settings chuno:

| Option | Choices |
|---|---|
| **Format** | JPEG, HEIC, TIFF (16-bit), PNG |
| **Quality** | 30 – 100 (JPEG/HEIC) |
| **Colour space** | sRGB (web/Instagram ke liye), Display P3 |
| **Resize to fit** | 1080, 1600, 2048, 2560, 3000, 4096, 6000 px (lambi side) |
| **Output sharpening** | None, Screen, Print |
| **Name** | Original naam, naam + "-edit", ya apna naam + number |
| **Metadata** | Camera EXIF/GPS rakhna ya hatana |
| **Watermark** | Size aur opacity ke saath (jaise "© Shot by Haris") |

4. **Export** dabao. *Show in Finder when done* on ho to folder khud khul jata hai.

![Export](images/feature-export.jpg)

> 💡 **Instagram ke liye:** JPEG, Quality 90, sRGB, Resize 2048 px, Sharpening: Screen.

---

## 9. Keyboard shortcuts

> ⌨️ **⌘/** dabao: saare shortcuts ki list. **Settings → Keyboard Shortcuts…** se apni marzi ki keys rakh sakte ho.

![Shortcuts](images/app-shortcuts.jpg)

| Kaam | Key | | Kaam | Key |
|---|---|---|---|---|
| Library | **G** | | Develop | **D** / **E** |
| Pichli / agli photo | **← / →** | | Survey | **N** |
| Stars | **0 – 5** | | Pick / Reject / Unflag | **P / X / U** |
| Colour labels | **6 – 9** | | Crop | **R** |
| Spot removal | **Q** | | Masks | **M** |
| White balance picker | **W** | | Mask overlay | **O** |
| Brush chhota / bara | **[ / ]** | | B&W on/off | **V** |
| Before / after | **\\** | | Split view | **Y** |
| Zoom | **Z / Space** | | Clipping | **J** |
| Panel chhupao | **Tab** | | Saare panels | **⇧ Tab** |
| Import | **⇧⌘I** | | Export | **⇧⌘E** |
| AI Cull | **⇧⌘K** | | Auto Tone | **⌘U** |
| Undo / Redo | **⌘Z / ⇧⌘Z** | | Virtual copy | **⌘'** |
| Copy / Paste settings | **⇧⌘C / ⇧⌘V** | | Sync | **⇧⌘S** |
| Naya preset | **⇧⌘N** | | Reset | **⇧⌘R** |
| Slideshow | **⌘ Return** | | Cancel / band | **Esc** |

---

## 10. Naya version install karna

1. Drive se naya **Bildfang-mac.zip** download karo aur kholo.
2. Purani app ko Applications se **Bin** mein daal do.
3. Nayi app Applications mein drag karo.
4. Terminal wali line **dobara** chalao (Step 4).

> ✅ Aap ki library, edits, presets aur shortcuts waise ke waise rehte hain.
> Purane **"SBH - Shot by Haris"** se aa rahe ho? Library khud mil jayegi. Agar Edit with Claude use karte ho to **File → Connect to Claude…** ek dafa dobara dabao aur Claude restart karo.

---

## 11. Do Macs aur Google Drive

- Library **Google Drive** pe ho to doosre Mac pe bhi Bildfang install karo (wahi 5 steps), aur library ke liye **Google Drive** chuno. Wahi photos aur edits mil jayenge.
- Google Drive for desktop mein **"Mirror files"** chuno (ya library folder ko *Available offline* karo). Is se RAW files jaldi khulti hain.
- **Ek waqt mein ek hi Mac pe edit karo.** Doosra Mac kuch seconds mein changes le leta hai.

---

## 12. Masle aur unka hal (FAQ)

**"Bildfang Not Opened" / "can't be opened" aata hai**
→ Step 4 ki Terminal line chalao. Line poori copy karo, `xattr` se le kar `.app` tak.

**Terminal mein "No such file or directory" aaya**
→ App abhi Applications mein nahi hai. Pehle Step 3 karo, phir line dobara chalao.

**Google Drive wala option nahi dikh raha**
→ Google Drive for desktop install aur sign in karo, phir **File → Change Library Location…**

**Photos dheere khul rahi hain**
→ Google Drive mein "Mirror files" ya "Available offline" on karo (Section 11).

**Claude Bildfang ko nahi dekh raha**
→ Bildfang khula rakho. **File → Connect to Claude…** dobara dabao, phir Claude ko **⌘Q** se band karke dobara kholo.

**Edit kharab ho gayi**
→ **⌘Z** se undo, History mein pichla qadam, ya **⇧⌘R** se reset. Original photo hamesha mehfooz hai.

**Light / dark look**
→ **View** menu mein Appearance se badlo.

![Light mode](images/app-library-light.jpg)

---

*Bildfang · by Haris · Mac + Windows*
