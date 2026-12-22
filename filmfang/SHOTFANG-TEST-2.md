# Shotfang + Filmfang: Mac test 2 (22.12.2026)

Branch `claude/mac-test-fixes`, code `3b41efa` (`claude/lucid-ramanujan-l4ur5v` merge ho chuki hai, koi conflict nahi).
Wahi MacBook Air, wahi 77 clips (4K, S-Log3, kul 17:22). Is test mein code nahi badla gaya. Pichla test: `SHOTFANG-TEST.md`.

## Update: teeno masle theek kiye gaye (22.12.2026, cull rules 8)

Neeche ka baqi report theek karne se **pehle** ki haalat batata hai.

| Masla | Ab |
|---|---|
| Doosri window | **1 window**: Filmfang band ho ya khuli (khuli par 3 mein se 3 baar), aur har baar bheja hua project khula |
| Purani session andheri | Session kholte hi 77 clips ki exposure khud dobara naapi aur save hui: saaton andhere clips −2.1…−2.7 se **−1.3** |
| 4794 | dastakhat wala hissa **bach gaya**: ab sirf 3.41–4.88 (tez pan) katta hai |
| 4826 | **bach gaya**: 0–44.54 poora |
| Self-test | 74 PASS / 0 FAIL (5 naye test) |

**Cull ab: 87 shots, 17:03 rakha (pehle 91 shots, 16:55), 22 hisse kate.** Shots kam is liye hain ke tukre jur gaye.

### Kya badla
- **Window:** `WindowGroup` ki jagah ek hi `Window`. `--open` / aakhri project sirf pehli baar khulta hai, purani file ab kaam ke upar dobara nahi khulti. Pehli baar window ka size 1600×960 (Shotfang 1400×860), us ke baad macOS yaad rakhta hai.
- **Exposure:** har value ke sath rules ka number save hota hai (`autoEVRules`). Purani values dobara naapi jati hain, cull se pehle. Jin clips ko haath se grade kiya ja chuka hai un ki purani value rehti hai, taake tayyar tasveer na badle. Thumbnails bhi nayi exposure dikhate hain.
- **Focus:** tasveer ke 6 hisse alag naape jate hain. Camera sakin ho aur ek hissa saaf rahe to matlab koi saamne se guzra hai, focus nahi gaya.
- **Shake:** haath ka ek akela jhatka ab "shaky" nahi; aage-peeche kaanpna ya bara jhatka pehle ki tarah katta hai.

### Doosri clips par asar
77 clips par purane aur naye rules ka muqabla kiya aur badli jagahon ke frames dekhe (5–10 per second):
- Naya rakha aur theek: 4802 (0–1.31), 4819 (4.75–5.38), 4973 (7.39–7.82), 4789 (9.73–11.15), 4794 (32.44–33.29).
- Kamzor bit ab phir kat gaya: 4789 (12.45–13.77).
- 4819 (9.90–12.25), jahan focus waqai peeche chala gaya tha, sahi tarah ab bhi katta hai.
- 4818, 4916, 4967, 4969: farq 0.2 s se kam.

### Yaad rahe
- Naye focus aur shake rules inhi 77 clips par tay hue hain, doosri footage par nahi azmaye.
- 4826 mein 6.5–7.1 s tasveer halki si naram hai (camera ghoomta hai), magar istemal ke laiq.
- 4846 aur 4987 mein chehre −1.3 par bhi kuch gehre hain; yeh hissa nahi badla.

## Khulasa (theek karne se pehle)

| Kya | Pehle | Ab |
|---|---|---|
| `build.sh` + self-test | 69 PASS / 0 FAIL | **69 PASS / 0 FAIL** |
| Cull (rules 7) | 90 shots, 16:36, 30 hisse kate | **91 shots, 16:55, 27 hisse kate** |
| 6 "ghalat kata" clips | 6 ghalat | **4 theek, 2 abhi bhi ghalat** (4794, 4826) |
| Bari timeline → Filmfang | atak jati thi | **Chalti hai** |
| Windows | – | Filmfang band ho: **1**. Pehle se khuli ho: **2** (bug) |
| Andhere clips | −2.1 se −2.7 | Nayi naap: **−1.3, chehre nazar aate hain**. Purani session mein **abhi bhi andhere** |

## Abhi baqi masle

1. **Filmfang khuli ho to doosri window khulti hai** (2 mein se 2 baar), aur us waqt purana project disk se dobara khul jata hai (neeche, hissa 3).
2. **Purani sessions ki exposure theek nahi hoti**: purani value file mein rehti hai aur dobara nahi naapi jati.
3. **4794 aur 4826** mein achha footage abhi bhi katta hai.

## 1. Build aur self-test

`build.sh` OK (~38 s, dono apps bane). Self-test: 69 PASS, 0 FAIL, `RESULT PASS`.

## 2. Cull, rules 7

Purani session kholte hi app ne khud dobara cull shuru kiya. 77 clips ~4 minute mein, garmi ki warning nahi. Pehli clip viewer mein foran nazar aayi.

**Tareeqa:** badli hui jagahon ke frames 5–12 per second par dekhe. Har ek frame nahi dekha, awaaz nahi suni.

| Clip | Ab kya kata (s) | Natija |
|---|---|---|
| 4916 | 5.51–6.01 | **Bach gaya**, sirf 0.5 s kata |
| 4787 | 5.03–5.88 | **Bach gaya**, sirf zoom kata (sahi) |
| 4790 | 27.60–28.03 | **Bach gaya**, sirf aakhri 0.4 s kata |
| 4785 | kuch nahi | **Bach gaya**, poora rakha |
| 4794 | 3.04–6.51 | **Abhi bhi ghalat**: 3.3–4.3 asli tez pan hai, magar ~4.6–6.5 (dulha sign karta hai) saaf aur sharp hai |
| 4826 | 5.50–7.30 "out of focus" | **Abhi bhi ghalat**: tasveer sharp hai, sirf ek aadmi camera ke saamne se guzarta hai |

Naye rules se jo kharab ya kamzor hisse ab rakhe gaye (chhoti baat):
- 4789, 12.45–13.77: sirf darwaze par aadmi ki peeth, kamzor shot.
- 4819, 5.38–6.05: camera upar ja raha hai.

Pehle bhi chhoot gaye the, ab bhi rakhe hain: 4790 (0–2.5, saamne aadmi/darwaza), 4829 (28.4–29.1), 4862 (12.6–12.8), 4880 (16.4–16.8), tez chhote zoom.

## 3. Send timeline → Filmfang (91 shots, 16:54)

- **Atakti nahi.** ~12 s ke andar tasveer, thumbnails aur waveform sab nazar aaye.
- Play shuru se aur beech (8:26) se chala. Beech mein kam az kam 10 s ke intezar mein timeline 11.2 s aage gayi. Scrub 8:26 aur 16:23 par sahi tasveer deta hai.
- Naapa nahi: giray hue frames, awaaz, aur poori 17 minute ki lagataar playback.
- Purana project overwrite nahi hota, naya number wala banta hai.

### Windows
- Filmfang band thi: **1 window**.
- Filmfang khuli thi: **2 windows**, 2 mein se 2 baar. Bheja hua project hi aakhir mein khula project tha.
- Wajah (code se, theek kar ke azmaya nahi): `NSWorkspace.open([url])` par SwiftUI ka `WindowGroup` nayi window banata hai.
- **Us ke sath ka khatra:** nayi window ka `onAppear` `--open` wala purana project disk se dobara kholta hai, `saveNow()` ke baghair. Isharah: project mein naapi hui exposure memory mein thi (Color page par −1.3), magar bhejte waqt jo file save hui us mein value khali thi. Yani jo tabdeeli abhi save na hui ho woh zaya ho sakti hai.
- Tajweez: `WindowGroup` ki jagah ek hi `Window`, aur `--open` / aakhri project sirf pehli baar kholna.

## 4. Andhere clips ki exposure

**Tareeqa:** test project se purani values nikaal di gayin taake Filmfang khud nayi naap le. Phir har clip Color page par ek jagah dekhi. Shotfang mein footage dobara import kar ke nahi azmaya; naapne wala function wahi hai.

| Clip | Pehle | Ab | Kaisi lagti hai |
|---|---|---|---|
| 4818 | −2.1 | −1.3 | Achhi, dono chehre saaf |
| 4862 | −2.1 | −1.3 | Achhi, chehre saaf |
| 4825 | −2.7 | −1.3 | Achhi, chehra saaf |
| 4824 | −2.6 | −1.3 | Theek, chehre nazar aate hain, thore gehre |
| 4826 | −2.4 | −1.3 | Theek, peeche baithe mehman thore gehre |
| 4846 | −2.3 | −1.3 | Kuch gehri: chehre pehchane jate hain magar roshan nahi |
| 4987 | −2.6 | −1.3 | Kuch gehri: imarat aur aasman sahi, dulha dulhan ke chehre saaye mein |

- Saaton clips had (−1.3) par ruki hain. 4846 aur 4987 ko abhi bhi haath se thora roshan karna behtar hoga.
- **Purani session mein asar nahi:** cull rules 7 se dobara hua, magar `autoEV` purani rahi (4824 ab bhi −2.6), aur Filmfang ko bhi wahi purani value gayi. Wajah: `open()` sirf un clips ko naapta hai jin ka `autoEV` khali ho. Tajweez: cull ki tarah exposure ka bhi version number, purani ho to dobara naapo.
- `open()` mein nayi naap ke baad save nahi hota, is liye project bina kisi tabdeeli ke band ho to agli baar phir naapna parta hai.

## Asal files

Test ke baad raw clips aur songs ka size aur tareekh wahi hai jo pehle thi.
