# Shotfang + Filmfang: Mac test (22.12.2026)

Branch `claude/mac-test-fixes`, code `841451b` (`claude/lucid-ramanujan-l4ur5v` merge ho chuki hai, koi conflict nahi).
MacBook Air, 10 cores. 77 asli clips, 4K, S-Log3, kul 17:22. Is test mein code nahi badla gaya.

## Khulasa

| Kya | Natija |
|---|---|
| `build.sh` | **OK**, ~23 s, `Shotfang.app` aur `Filmfang.app` dono bane, self-test 69 PASS / 0 fail |
| Cull | **Zyada tar OK**: kharab hisse kat jate hain, magar ~16 s achha footage bhi kata |
| Send timeline → Premiere Pro | **OK**: 90 shots, 0 offline |
| Send timeline → Filmfang | **FAIL**: project banta aur khulta hai, phir atak jata hai (sab kala, play nahi) |
| S-Log3 exposure | **Aadha OK**: bahar ke shots normal, andar ke kai shots bohat andhere |

## Sab se zaroori: 2 bugs

### 1. Filmfang bari timeline par hamesha ke liye atak jata hai
- 90 shots wali timeline khulte hi viewer kala, thumbnails khali, Play kuch nahi karta. 1:43 minute baad bhi wahi haal. App band kar ke dobara kholi: phir wahi (2 mein se 2 baar).
- Wajah (process ka sample): `WaveStore.get` har clip ke liye ek sath `Waveform.peaks` ka Task shuru karta hai, koi had nahi. `copyNextSampleBuffer()` thread ko rok kar intezar karta hai. 10 Tasks ne Swift ke tamam 10 threads bhar diye aur sab wahin ruke rahe, is liye thumbnails aur player ko thread nahi milta.
- Saboot: isi project ki 8 clips wali nakal foran chali (tasveer, waveform, playback). 77 clips media pool mein aur sirf 6–8 timeline par: yeh bhi chali.
- Tajweez: ek waqt mein 2–3 waveforms, aur yeh kaam alag DispatchQueue par, Swift ke cooperative threads par nahi.

### 2. Auto exposure andar ke shots ko bohat andhera kar deta hai
- Bohat andhere (chehre siyah ya mushkil se nazar aate hain): 4824 (−2.6), 4825 (−2.7), 4826 (−2.4), 4846 (−2.3), 4987 (−2.6).
- Andhere: 4818 (−2.1), 4862 (−2.1), 4961 (−1.7), 4829 (−1.4, thora sa).
- 4967 (−1.5): safed kapra grey lagta hai.
- Wajah: `measureExposure` poore frame ke median ko 0.16 par lata hai. Jahan safed deewar, khirki ya safed kapra frame bhar de, wahan median ooncha hota hai aur poori tasveer neeche khinch jati hai. Chehre nahi dekhe jate.
- Tajweez: minus ki had chhoti (maslan −1.3 tak), ya chehre mile to unhi se naapna, ya sirf itna kam karna ke highlights na jalen.

## 1. Cull

77/77 clips check hue, taqreeban 4–6 minute mein, Mac ne garmi ki warning nahi di. Natija: **90 shots, 16:36 rakha, 17:22 mein se**; 30 hisse kate.

**Tareeqa:** 77 clips ke frames 2 per second par dekhe, mushkil jagahen 5–12 per second par, aur 4785, 4787, 4789, 4790 Shotfang ke apne viewer mein scrub kiye. Har ek frame aankh se nahi dekha, poore clips asal raftaar par nahi chalaye, awaaz nahi suni.

### Sahi kata

| Clip | Hissa (s) | Kya tha |
|---|---|---|
| 4787 | 5.0–6.1 | tez zoom |
| 4789 | 9.7–14.0 | darwaze par hilta camera (11–12.4 sab se bura) |
| 4790 | 27.4–28.0 | aakhir ka jhatka |
| 4794 | 0–1.76, 22.8–25.5, 31.5–33.3 | tez dhundla pan, camera ghoomna |
| 4802 | 8.1–8.9 | jhatka |
| 4815 | 8.1–9.25, 16.4–18.0 | focus/hilna, aakhir mein phool samne |
| 4819 | 9.9–12.25 | focus peeche logon par, haath dhundle |
| 4829 | 38.1–39.0 | jaldi se frame badalna |
| 4804, 4817, 4818, 4893, 4969, 4973 | aakhri 0.1–0.6 | recording band karte waqt ka hilna |

Gimbal settle: shuru/aakhir ke jhatke zyada tar kat gaye. Pichli dafa ki do ghaltiyan theek hain: 4794 ka shuru ab kat gaya, 4790 ka 5.7–6.6 wala achha shot ab bach gaya.

### Achha footage jo ghalat kata (~16 s)

| Clip | Hissa (s) | Kyun achha hai |
|---|---|---|
| 4916 | 1.2–6.9 | dulha dulhan ki selfie, saaf; sab se bara nuqsan (jhatka sirf 5–6.8 ke andar kahin) |
| 4787 | 6.1–8.5 | zoom ke baad mehman, tika hua camera |
| 4790 | 25.0–27.4 | dono photographers, saaf |
| 4785 | 4.6–6.5 | aahista aur saaf pan |
| 4794 | 4.6–6.5 | dulha dastakhat karte hue, saaf |
| 4826 | 5.5–7.3 | "focus" likha hai, magar tasveer saaf hai; aadmi samne se guzarta hai |
| 4973 | 7.4–7.8 | phool saaf focus mein |

Zyada tar mein ek asli jhatke ke sath aas paas ka achha hissa bhi chala gaya ("end of recording", "too short").

### Kharab hissa jo bach gaya

| Clip | Hissa (s) | Kya hai |
|---|---|---|
| 4790 | 0–2.5 | aadmi aur darwaza samne, koi shot nahi |
| 4829 | 28.4–29.1 | tez zoom |
| 4862 | 12.6–12.8 | tez zoom |
| 4880 | 16.4–16.8 | chhota zoom |

Baqi clips mein koi saaf ghalti nazar nahi aayi.

## 2. Send timeline…

**Premiere Pro (2027): OK**
- XML bani, Premiere khud khula aur sequence aa gayi: 3840×2160, 59.94 fps, 16:36.
- 90 video + 90 audio clips, 0 offline, koi khali jagah nahi, 77 files sab mil gayin.
- Dhyan: Premiere apna project us folder mein rakhta hai jo pichli dafa istemal hua, Shotfang ke folder mein nahi.
- Premiere mein S-Log3 waisi hi flat hai: exposure/LUT XML ke sath nahi jati.

**Filmfang: FAIL**
- Naya project ban gaya (90 shots, 16:35:21), magar bug 1 ki wajah se istemal nahi ho sakta.
- Pehli baar ek hi project ki 2 windows khulin. Shayad is liye ke Shotfang file bhi bhejta hai aur `--open` bhi; terminal se sirf `--open` ke sath ek hi khuli.

## 3. S-Log3 exposure

Chhote test projects se dekha (bug 1 se bachne ke liye): 77 clips ke thumbnails mein se zyada tar, aur 19 clips bare viewer mein.
- **Normal:** 4785, 4787, 4789, 4790, 4871, 4962 aur bahar ke zyada tar shots. Aasman, deewar aur safed kapre mein detail hai, kuch jala hua nahi.
- **Andhera:** bug 2 ki list.

## Chhoti batein
- Import ke waqt ~45–60 s sirf "Reading 77 file(s)…" likha rehta hai, ginti nahi; lagta hai app atak gayi.
- Shotfang ka viewer kala rehta hai jab tak kisi clip par click na karo.
- Compile mein ek asli warning: `cm` istemal nahi hota.
- Purana Filmfang project naye version mein khulte hi khud dobara cull hone lagta hai (naya engine), yani purane Keep/Drop faisle badal sakte hain. Sirf ek copy par dekha; khatam hone tak nahi chalaya.
