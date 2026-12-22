# Shotfang test 4: v0.3, rules 9 (22 Dec 2026)

MacBook Air, macOS 27.2, Swift 6.4.4. 77 clips (Sony ZV-E1, S-Log3, 59.94 aur 119.88 fps), 17:22.
Build: branch `claude/lucid-ramanujan-l4ur5v`, commit `98a95e4`. Sab kuch `/Applications/Shotfang.app` se.

## Khulasa

| Kya | Natija |
|---|---|
| Fresh install, version `v0.3 · rules 9` | theek |
| **Cull button (kai clips ek saath)** | **kaam nahi karta** |
| Rules 9, pehle 20 clips | bara shake, blur ya flash nahi bacha; 2 jagah achha footage kata |
| Couple shoot: baat-cheet katna | kuch nahi kata |
| Send timeline: Premiere Pro aur Filmfang | V1 theek; V2 mein ghaltiyan; 5 shots ghayab |

## 1. Sab se bara masla: Cull button

Cull dabane par saare clips check hote hain (77 clips, 3.5 min), lekin **har result list ke pehle clip par likha jata hai**. Baqi clips khali rehte hain aur button "Culling…" par atak jata hai.

- Pehli koshish: "Analysed 77 clip(s): keeping 11 s of 1042 s (1%)". 4785 (6.5 s lambi) par 11.01 s ka shot aa gaya, jo 4987 ki lambai hai.
- Doosri koshish, app dobara khol kar: 13 clips ke baad bhi sirf ek naya clip (4787) bhara, aur us ka result bar bar badalta raha.
- Ek ek clip chun kar "Analyse" dabane se result sahi clip par aata hai.

Jagah: `analyze(_:)` in `App/AppState+Ops.swift`. Task group se wapas aane wala index `i` hamesha 0 lagta hai. Clip IDs alag alag hain (77 mein se 77). Yeh function rules 8 wale build mein bhi bilkul yehi tha aur wahan theek chala. Farq yeh hai ke rules 9 mein `CullResult` mein do naye fields hain. **Andaza** (sabit nahi): release build mein compiler bare tuple `(Int, CullResult?, String?)` ko ghalat parhta hai. Azmane ke liye: index ki jagah clip ki `UUID` ek chhote struct mein wapas karein.

Neeche ke saare natije isi liye clips ko ek ek kar ke "Analyse" karne se aaye hain.

## 2. Rules 9 ka natija

77 clips: **89 shots, 16:27 of 17:22**. Pehle 20 clips (4785 se 4818): 27 shots, 306 of 343 s, 16 hisse kate.

Kaise dekha: 20 clips ki sheets 2 se 8 frames per second, shak wale hisse 8 se 20 frames per second, aur har frame ka hilna ek alag tool (ffmpeg vidstab) se naapa. Har ek frame aankh se nahi dekha, aur awaz nahi suni.

### Kya kuch kharab bacha?

Bara shake, flash ya focus miss: **nahi mila**. Chhoti cheezein jo bach gayin:

| Clip | Waqt | Kya |
|---|---|---|
| 4804 | 5.5 se 6.0 s | camera nayi jagah jane lagta hai |
| 4818 | 28.9 se 29.2 s | camera neeche jane lagta hai |
| 4817 | 10.2 se 10.4 s | aakhir mein halka jhatka |
| 4787 | 8.4 se 8.5 s | aakhri frames mein chhota jhatka |
| 4790 | 5.3 se 6.4 s | ek shakhs lens ke bilkul samne se guzarta hai |

Pehle chaar clip ya shot ke aakhir mein hain: aakhir ki trimming thori zyada honi chahiye.

### Kya kuch achha ghalat kata?

| Clip | Waqt | Kya |
|---|---|---|
| 4794 | 4.9 se 6.1 s | dastakhat ka saaf, thehra hua hissa (6.2 s par ek asli jhatka hai) |
| 4802 | 0 se 1.6 s | camera sakin; darwaza kholne wali khatoon samne hain, is liye "out of focus" samjha gaya |

Baqi katai durust: 4789, 4790, 4794 aur 4815 ke tez pan, zoom aur jhatke.

## 3. Couple shoot

Wahi 20 clips "Couple shoot" ke saath dobara check hue (20 mein se 20 par "couple shoot" likha aaya). **Ek bhi hissa baat-cheet ki wajah se nahi kata**; saare 20 results "event" jaise hi hain.

In mein baat karte log nazar aate hain: 4792 (1.2 se 3 s, dulha dulhan se) aur 4818 (5.3 se 6.7 s, dulha camera ki taraf). Awaz nahi suni, yeh munh ki harkat dekh kar hai.

Wajah: munh ke hilne ki limit 0.035 hai. App wala hi tareeqa alag se chalaya:

| Clip | Sab se zyada harkat |
|---|---|
| 4792 (baat) | 0.024 |
| 4796 | 0.024 |
| 4811 (khamosh) | 0.018 |
| 4804 (khamosh) | 0.017 |
| 4818 | 0.039, lekin sirf 0.6 s ke qareeb, 1 s se kam |

Baat aur khamoshi ke beech farq chhota hai, is liye sirf limit neeche karna kaafi nahi hoga. Chehra 5 dafa per second dekha jata hai; 10 se 15 dafa behtar ho sakta hai.

## 4. Send timeline

**68 scenes, 68 best (V1), 16 alternates (V2, orange, band).**

| | V1 | V2 | Awaz |
|---|---|---|---|
| Filmfang | 68 chalu, koi gap nahi | 16, sab band, orange | 68 |
| Premiere Pro 2027 | 68 | 16, orange, XML mein sab band | 68 |

Dono mein 12:21 ki V1 timeline khuli, sahi project, Filmfang ki ek hi window. Masle:

1. **5 usable shots kahin nahi jate** (68 + 16 = 84, shots 89 the): 4805, 4807, 4828, 4837 aur 4829 ka pehla hissa (0 se 28.2 s). Ek group se sirf 2 alternates liye jate hain, baqi bina bataye chhoot jate hain. 4807 ka score 88 hai aur us mein taqreeb ke dauran jora hai.
2. **Alag scenes ek group ban gaye.** 4825 (dulha ke dastakhat) aur 4824 (dulhan ke dastakhat): dulhan wala V2 par band hai. 4864 aur 4871 alag jagah hain. Kamre ke aam shots (mehmaan, taqreeb, family photo) zanjeer ki tarah jur kar ek hi group ban gaye.
3. **V2 ke clips ek doosre par charhte hain:** 4811 par 4834 (11.5 s), aur 4818 par 4824 (0.2 s).
4. **V2 apne scene se aage nikal jata hai:** 16 mein se 15 alternates apne scene ke khatam hone ke baad bhi chalte hain (0.5 se 22 s zyada). In mein se 4 (har group ka doosra alternate: 4813, 4924, 4981, 4984) shuru hi apne scene ke baad hote hain. Chalu karne par woh agle shots chhupa dega.

## 5. Baqi baatein

- **Purana project khud badal gaya, phir wapas rakha.** Claude ka Filmfang connector jab chalta hai to Filmfang khud khol deta hai. Us ne aakhri project khola, naye rules se us ki purani cull mita di aur save kar diya. Backup se bilkul asal file wapas rakhi (checksum same). Behtar: purane project ko dobara cull karne se pehle poochha jaye, ya pehle copy rakhi jaye.
- App dobara kholne par Shotfang ki window chhoti (1100 × 708) khulti hai.
- "Send timeline" ki khidki khuli ho to Shotfang quit nahi hota.
- Merge nahi kiya: is branch ki rules 8 wali fixes (`4c7e0b8`) aur rules 9 paanch code files mein takrate hain, aur conflict hal karna code badalna hota. Test ke liye rules 9 wali branch bilkul jaisi hai waisi build hui.
- Self-test nahi chalaya: woh projects folder mein ek demo file dobara likhta hai.
- Garmi ki koi warning nahi. Raw files test se pehle aur baad mein same.

## Pehle kya theek karna chahiye

1. Cull button (section 1): is ke baghair app istemal nahi ho sakti.
2. Timeline se ghayab shots aur V2 ki jagah (section 4).
3. Baat-cheet ki pehchan (section 3).
4. 4794 aur 4802 wali katai, aur clip ke aakhir ki trimming (section 2).

## Baad mein theek kiya: v0.4, rules 10 (22 Dec 2026)

Rules 8 wali branch aur v0.3 jor di gayi hain. Shake ki sakht limit (0.0050), jerk, flash aur 0.3 s margin v0.3 wale hi hain. Us ke saath rules 8 ki pehchan bhi hai ke koi lens ke qareeb se guzar raha hai.

| | v0.3 | v0.4 |
|---|---|---|
| Cull button, 77 clips | sab results pehle clip par | har result apne clip par (77 of 77), 3.5 min |
| Shots | 89, 987 s | 88, 992 s |
| Timeline | 68 V1 + 16 V2, 5 ghayab | 82 V1 + 6 V2 = 88, koi ghayab nahi |
| Alternates apne scene se bahar | 15 of 16 | 0 of 6 |

- **Cull button:** self-test ne bug pakra (6 clips, 6 results sab pehle clip par). Number wala tuple hata kar har result apne clip ki ID saath lata hai; wahi test ab pass hai.
- **Cull ka farq sirf 3 clips mein:** 4802 (0 se 1.6 s) wapas aaya; 4962 (5.6 se 8.0 s) aur 4973 (7.0 se 8.1 s) bhi, dono dekhe, saaf hain.
- **Scenes:** group ka har shot baqi sab se milna chahiye (pehle zanjeer banti thi), had 0.6 se 0.55. Is had ko sirf is shaadi ke 89 shots par dekha gaya hai.
- **Alternates:** bilkul apne best shot ke upar, us se lambe nahi (lamba ho to beech ka hissa; baqi kinare kheench kar milta hai). Doosra alternate V3 par.
- Filmfang aur Premiere Pro 2027 dono mein check: 82 + 6, awaz 82, koi gap nahi.
- Self-test: sab pass.

Abhi baqi: 4794 ki katai (4.9 se 6.1 s), shots ke aakhir ka halka hilna, aur purane project ka khulte hi dobara cull hona.

## v0.5, rules 11: couple shoot mein baat-cheet (22 Dec 2026)

Ab har chehra (sirf sab se bara nahi) 15 dafa per second dekha jata hai, aur munh ke asal pixels ki harkat naak se compare hoti hai. Baat tab mani jati hai jab 1.5 s ke andar munh naak se zyada hile, kam se kam do dafa alag alag khule aur beech mein taqreeban band ho. Hansi, muskurahat, sar ghumana aur side pose baat nahi mane jate.

77 clips "couple shoot" ke taur par cull hue. Baat 9 clips mein kati, 1 s se lambi:

| Clip | Kata |
|---|---|
| 4792 | 0 se 3.2 s |
| 4796 | 0 se 4.0 s, 6.6 se 10.9 s |
| 4803 | 0 se 2.6 s |
| 4818 | 4.9 se 7.3 s |
| 4824 | 10.4 se 12.4 s, 15.7 se 18.0 s |
| 4829 | 67.2 se 71.2 s |
| 4915 | 12.2 s se aakhir tak |
| 4916 | 15.5 s se aakhir tak |
| 4947 | 7.8 se 10.0 s |

- Aankh se 15 baat wale hisse chune the: 11 pakre gaye, 4 reh gaye (4802 ka 3 se 4.9 s, 4796 ka 3.9 se 5 s, 4916 ka 12.9 se 13.6 s, 4947 ka 4.3 se 5.1 s). Aakhri clips ki baat mukhtasar hai.
- Hansi wale hisse (4820, 4871) poore bache. Aankh se dekhi strips mein kisi hansi, muskurahat ya bose ko baat nahi samjha gaya.
- Chehra tasveer ki unchai ke 7% se chhota ho to faisla nahi hota. Bina is had ke 4802 aur 4827 mein khamosh log ghalat kate the.
- Portrait aur ghumai hui video (90, 180, 270) mein bhi pakarta hai.
- Events ka natija nahi badalta, aur unhein dobara cull nahi kiya jata. Couple shoot ka cull taqreeban 1.7 guna waqt leta hai (77 clips: 6 min, event mein 3.5 min).
- Self-test: sab pass, hansi, sar ghumane aur side pose ke naye tests samet.
- Awaz nahi suni gayi; label sirf tasveer dekh kar hain. Rule isi shaadi par bana aur isi par jancha gaya, is liye asal couple shoot par dekhna baqi hai.

**App ki khidki mein test (v0.5 installed):** Scene "Couple shoot" chun kar Cull dabaya. 77 mein se 77 clips ka apna natija, 94 shots, 958 s rakhe gaye, taqreeban 5 min. Baat unhi 9 clips mein, unhi jagahon par kati; baqi 68 clips ka natija event mode jaisa hi raha. Mac ne garmi ki koi warning nahi di, raw files waise hi hain.
