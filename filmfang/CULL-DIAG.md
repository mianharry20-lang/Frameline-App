# Filmfang cull diagnose

77 clips, 116 hisse (88 KEEP, 28 drop), strictness normal. Har hissa frames se dekha gaya.

Tareeqa: shuru, beech aur aakhir ka frame, aur beech se 0.1 s ke faasle par 4 frames (kareeb se kate hue). Shak wale hisson ke 8 frames ki patti bhi dekhi, aur 18 lambay ya shak wale hisson ke 12 frames poore hisse mein phaile hue. Lambay hisson mein do frames ke beech ki chhoti kharabi reh sakti hai. Aankh ka faisla sirf frames par hai, chalti video par nahi.

**Yaad rahe:** ye clips pehle se film ke liye chuni hui hain, bilkul kachi footage nahi. Is liye "kharab KEEP" ki ginti asli raw footage se kam aayegi.

File | start–end | Filmfang | Claude ki aankh | focus median/worst | shake median/worst | resolution, fps
---|---|---|---|---|---|---
20260925_zve1_4785.MP4 | 0.00–6.51 | KEEP: people talking: kept whole | theek | 0.94/0.89 | 0.0011/0.0036 | 3840×2160, 59.94
20260925_zve1_4787.MP4 | 0.00–4.84 | KEEP | theek | 0.89/0.88 | 0.0008/0.0013 | 3840×2160, 59.94
20260925_zve1_4787.MP4 | 4.84–6.11 | drop: camera moving, shaky | shaky (pan mein motion blur) | 0.81/0.76 | 0.0091/0.0122 | 3840×2160, 59.94
20260925_zve1_4787.MP4 | 6.11–8.51 | KEEP | theek | 0.80/0.77 | 0.0021/0.0027 | 3840×2160, 59.94
20260925_zve1_4788.MP4 | 0.00–7.01 | KEEP | theek | 0.87/0.78 | 0.0006/0.0013 | 3840×2160, 59.94
20260925_zve1_4789.MP4 | 0.00–3.17 | drop: camera moving, shaky, start of recording, too short | shaky (chalte hue; pehla ~1 s zyada roshan) | 0.75/0.71 | 0.0050/0.0106 | 3840×2160, 59.94
20260925_zve1_4789.MP4 | 3.17–5.77 | KEEP | theek | 0.84/0.82 | 0.0016/0.0028 | 3840×2160, 59.94
20260925_zve1_4789.MP4 | 5.77–7.17 | drop: camera moving, shaky | theek | 0.83/0.81 | 0.0048/0.0062 | 3840×2160, 59.94
20260925_zve1_4789.MP4 | 7.17–9.58 | KEEP | theek | 0.84/0.80 | 0.0013/0.0022 | 3840×2160, 59.94
20260925_zve1_4789.MP4 | 9.58–14.01 | drop: camera moving, end of recording, shaky | shaky (motion blur) | 0.82/0.67 | 0.0075/0.0243 | 3840×2160, 59.94
20260925_zve1_4790.MP4 | 0.00–8.31 | drop: camera moving, out of focus, shaky, start of recording, too short | theek ~3.0 s se (0–3 s shaky) | 0.76/0.59 | 0.0029/0.0073 | 3840×2160, 59.94
20260925_zve1_4790.MP4 | 8.31–20.52 | KEEP | theek | 0.86/0.78 | 0.0009/0.0013 | 3840×2160, 59.94
20260925_zve1_4790.MP4 | 20.52–21.86 | drop: camera moving | theek | 0.77/0.76 | 0.0029/0.0040 | 3840×2160, 59.94
20260925_zve1_4790.MP4 | 21.86–27.33 | KEEP | theek | 0.78/0.76 | 0.0012/0.0021 | 3840×2160, 59.94
20260925_zve1_4790.MP4 | 27.33–28.03 | drop: camera moving, end of recording, shaky | shaky (end par ghoomna) | 0.72/0.68 | 0.0043/0.0054 | 3840×2160, 59.94
20260925_zve1_4792.MP4 | 0.00–5.51 | KEEP: people talking: kept whole | theek | 0.80/0.77 | 0.0009/0.0017 | 3840×2160, 59.94
20260925_zve1_4794.MP4 | 0.00–2.60 | KEEP: people talking | shaky (tez pan, motion blur) | 0.67/0.54 | 0.0065/0.0123 | 3840×2160, 59.94
20260925_zve1_4794.MP4 | 2.60–6.67 | drop: out of focus, shaky | blurry + shaky (beech mein tez pan) | 0.59/0.48 | 0.0082/0.0111 | 3840×2160, 59.94
20260925_zve1_4794.MP4 | 6.67–14.55 | KEEP: people talking | theek | 0.76/0.71 | 0.0007/0.0029 | 3840×2160, 59.94
20260925_zve1_4794.MP4 | 14.55–25.56 | drop: out of focus, shaky | theek ~22.5 s tak (us ke baad tez pan aur blurry) | 0.75/0.54 | 0.0027/0.0101 | 3840×2160, 59.94
20260925_zve1_4794.MP4 | 25.56–45.55 | KEEP: people talking | theek (31.6–32.8 par tez pan) | 0.77/0.67 | 0.0008/0.0058 | 3840×2160, 59.94
20260925_zve1_4796.MP4 | 0.00–16.52 | KEEP: people talking: kept whole | theek | 0.72/0.69 | 0.0005/0.0015 | 3840×2160, 59.94
20260925_zve1_4802.MP4 | 0.00–0.70 | drop: start of recording | theek | 0.70/0.61 | 0.0028/0.0039 | 3840×2160, 59.94
20260925_zve1_4802.MP4 | 0.70–53.05 | KEEP: people talking: kept whole | theek | 0.84/0.75 | 0.0009/0.0018 | 3840×2160, 59.94
20260925_zve1_4803.MP4 | 0.00–8.51 | KEEP: people talking: kept whole | theek | 0.84/0.83 | 0.0006/0.0008 | 3840×2160, 59.94
20260925_zve1_4804.MP4 | 0.00–6.01 | KEEP: people talking: kept whole | theek | 0.82/0.78 | 0.0005/0.0028 | 3840×2160, 59.94
20260925_zve1_4805.MP4 | 0.00–5.51 | KEEP: people talking: kept whole | theek | 0.91/0.90 | 0.0005/0.0012 | 3840×2160, 59.94
20260925_zve1_4807.MP4 | 0.00–16.02 | KEEP: people talking: kept whole | theek | 0.82/0.81 | 0.0005/0.0007 | 3840×2160, 59.94
20260925_zve1_4811.MP4 | 0.00–17.52 | KEEP: people talking: kept whole | theek | 0.89/0.86 | 0.0005/0.0009 | 3840×2160, 59.94
20260925_zve1_4812.MP4 | 0.00–4.00 | KEEP | theek | 0.91/0.90 | 0.0005/0.0011 | 3840×2160, 59.94
20260925_zve1_4813.MP4 | 0.00–9.51 | KEEP: people talking: kept whole | theek | 0.91/0.90 | 0.0003/0.0005 | 3840×2160, 59.94
20260925_zve1_4814.MP4 | 0.00–33.53 | KEEP: people talking: kept whole | theek | 0.85/0.83 | 0.0003/0.0006 | 3840×2160, 59.94
20260925_zve1_4815.MP4 | 0.00–18.00 | KEEP: people talking: kept whole | theek (aakhri ~2.5 s mein samne phool aa jate hain) | 0.72/0.64 | 0.0015/0.0074 | 3840×2160, 59.94
20260925_zve1_4817.MP4 | 0.00–10.18 | KEEP | theek | 0.76/0.73 | 0.0006/0.0008 | 3840×2160, 59.94
20260925_zve1_4817.MP4 | 10.18–10.51 | drop: end of recording, shaky | theek | 0.69/0.69 | 0.0051/0.0056 | 3840×2160, 59.94
20260925_zve1_4818.MP4 | 0.00–9.18 | KEEP | theek | 1.00/0.94 | 0.0013/0.0024 | 3840×2160, 59.94
20260925_zve1_4818.MP4 | 9.18–9.64 | drop: shaky | theek | 0.82/0.81 | 0.0048/0.0053 | 3840×2160, 59.94
20260925_zve1_4818.MP4 | 9.64–29.13 | KEEP | theek | 0.86/0.78 | 0.0009/0.0021 | 3840×2160, 59.94
20260925_zve1_4818.MP4 | 29.13–29.53 | drop: camera moving, end of recording, out of focus, shaky | blurry (pan) | 0.67/0.63 | 0.0051/0.0056 | 3840×2160, 59.94
20260925_zve1_4819.MP4 | 0.00–0.23 | drop: out of focus, start of recording | blurry (focus abhi aa raha hai) | 0.65/0.61 | 0.0022/0.0023 | 3840×2160, 59.94
20260925_zve1_4819.MP4 | 0.23–4.30 | KEEP | theek | 0.95/0.82 | 0.0013/0.0020 | 3840×2160, 59.94
20260925_zve1_4819.MP4 | 4.30–7.24 | drop: camera moving, out of focus, shaky | blurry + shaky | 0.79/0.63 | 0.0070/0.0096 | 3840×2160, 59.94
20260925_zve1_4819.MP4 | 7.24–9.84 | KEEP | theek | 0.94/0.82 | 0.0014/0.0035 | 3840×2160, 59.94
20260925_zve1_4819.MP4 | 9.84–12.38 | drop: out of focus | blurry (focus peeche wale par, haathon par nahi) | 0.55/0.50 | 0.0010/0.0012 | 3840×2160, 59.94
20260925_zve1_4819.MP4 | 12.38–14.01 | KEEP | theek | 1.05/0.85 | 0.0008/0.0026 | 3840×2160, 59.94
20260925_zve1_4820.MP4 | 0.00–12.51 | KEEP: people talking: kept whole | theek | 0.81/0.75 | 0.0005/0.0009 | 3840×2160, 59.94
20260925_zve1_4824.MP4 | 0.00–20.52 | KEEP: people talking: kept whole | theek | 0.79/0.77 | 0.0006/0.0011 | 3840×2160, 59.94
20260925_zve1_4825.MP4 | 0.00–17.52 | KEEP | theek | 0.81/0.78 | 0.0006/0.0010 | 3840×2160, 59.94
20260925_zve1_4826.MP4 | 0.00–44.54 | KEEP: people talking: kept whole | theek | 0.76/0.70 | 0.0009/0.0030 | 3840×2160, 59.94
20260925_zve1_4827.MP4 | 0.00–25.02 | KEEP: people talking: kept whole | theek | 0.83/0.78 | 0.0009/0.0013 | 3840×2160, 59.94
20260925_zve1_4828.MP4 | 0.00–8.01 | KEEP | theek | 0.85/0.83 | 0.0007/0.0012 | 3840×2160, 59.94
20260925_zve1_4829.MP4 | 0.00–92.09 | KEEP: people talking: kept whole | theek | 0.83/0.75 | 0.0008/0.0018 | 3840×2160, 59.94
20260925_zve1_4834.MP4 | 0.00–7.01 | KEEP | theek | 0.85/0.82 | 0.0005/0.0010 | 3840×2160, 59.94
20260925_zve1_4837.MP4 | 0.00–7.01 | KEEP | theek | 0.85/0.83 | 0.0004/0.0006 | 3840×2160, 59.94
20260925_zve1_4846.MP4 | 0.00–3.84 | KEEP | theek | 0.77/0.74 | 0.0009/0.0015 | 3840×2160, 59.94
20260925_zve1_4846.MP4 | 3.84–4.00 | drop: camera moving, end of recording | theek | 0.77/0.76 | 0.0039/0.0039 | 3840×2160, 59.94
20260925_zve1_4861.MP4 | 0.00–6.01 | KEEP: people talking: kept whole | theek (chhat ka decor, jaan bujh kar liya shot) | 1.03/1.02 | 0.0008/0.0014 | 3840×2160, 59.94
20260925_zve1_4862.MP4 | 0.00–26.03 | KEEP: people talking: kept whole | theek | 0.81/0.71 | 0.0009/0.0020 | 3840×2160, 59.94
20260925_zve1_4863.MP4 | 0.00–8.51 | KEEP | theek | 0.95/0.91 | 0.0003/0.0007 | 3840×2160, 59.94
20260925_zve1_4864.MP4 | 0.00–5.51 | KEEP | theek | 0.83/0.80 | 0.0004/0.0006 | 3840×2160, 59.94
20260925_zve1_4871.MP4 | 0.00–7.51 | KEEP: people talking: kept whole | theek | 0.82/0.78 | 0.0005/0.0007 | 3840×2160, 59.94
20260925_zve1_4873.MP4 | 0.00–8.51 | KEEP: people talking: kept whole | theek | 0.87/0.81 | 0.0004/0.0005 | 3840×2160, 59.94
20260925_zve1_4878.MP4 | 0.00–11.51 | KEEP: people talking: kept whole | theek | 0.86/0.82 | 0.0006/0.0009 | 3840×2160, 59.94
20260925_zve1_4880.MP4 | 0.00–4.74 | drop: out of focus | theek | 0.91/0.90 | 0.0005/0.0007 | 3840×2160, 59.94
20260925_zve1_4880.MP4 | 4.74–21.02 | KEEP: people talking | theek | 0.88/0.86 | 0.0006/0.0012 | 3840×2160, 59.94
20260925_zve1_4892.MP4 | 0.00–7.51 | KEEP | theek | 0.93/0.91 | 0.0009/0.0017 | 3840×2160, 59.94
20260925_zve1_4893.MP4 | 0.00–12.50 | KEEP: people talking: kept whole | theek | 0.85/0.83 | 0.0004/0.0011 | 3840×2160, 59.94
20260925_zve1_4899.MP4 | 0.00–4.50 | KEEP | theek | 0.91/0.90 | 0.0008/0.0021 | 3840×2160, 59.94
20260925_zve1_4915.MP4 | 0.00–15.52 | KEEP: people talking: kept whole | theek | 0.85/0.82 | 0.0008/0.0017 | 3840×2160, 59.94
20260925_zve1_4916.MP4 | 0.00–18.52 | KEEP: people talking: kept whole | theek | 0.87/0.78 | 0.0009/0.0026 | 3840×2160, 59.94
20260925_zve1_4924.MP4 | 0.00–0.57 | drop: out of focus, start of recording | theek | 0.85/0.84 | 0.0009/0.0010 | 3840×2160, 59.94
20260925_zve1_4924.MP4 | 0.57–4.50 | KEEP | theek | 0.81/0.78 | 0.0009/0.0018 | 3840×2160, 59.94
20260925_zve1_4926.MP4 | 0.00–7.01 | KEEP | theek | 0.95/0.91 | 0.0004/0.0015 | 3840×2160, 119.88
20260925_zve1_4928.MP4 | 0.00–6.01 | KEEP: people talking: kept whole | theek | 0.83/0.66 | 0.0008/0.0013 | 3840×2160, 119.88
20260925_zve1_4930.MP4 | 0.00–4.50 | KEEP: people talking: kept whole | theek | 0.93/0.80 | 0.0005/0.0018 | 3840×2160, 119.88
20260925_zve1_4931.MP4 | 0.00–4.00 | KEEP | theek | 0.93/0.88 | 0.0006/0.0007 | 3840×2160, 119.88
20260925_zve1_4933.MP4 | 0.00–5.51 | KEEP | theek | 0.87/0.80 | 0.0009/0.0013 | 3840×2160, 119.88
20260925_zve1_4935.MP4 | 0.00–8.51 | KEEP | theek | 0.87/0.81 | 0.0006/0.0011 | 3840×2160, 119.88
20260925_zve1_4939.MP4 | 0.00–5.51 | KEEP | theek | 0.80/0.77 | 0.0004/0.0005 | 3840×2160, 119.88
20260925_zve1_4941.MP4 | 0.00–5.00 | KEEP | theek | 0.87/0.82 | 0.0008/0.0011 | 3840×2160, 119.88
20260925_zve1_4942.MP4 | 0.00–4.50 | KEEP | theek | 0.89/0.87 | 0.0007/0.0013 | 3840×2160, 119.88
20260925_zve1_4946.MP4 | 0.00–10.01 | KEEP | theek | 0.83/0.78 | 0.0004/0.0006 | 3840×2160, 119.88
20260925_zve1_4947.MP4 | 0.00–18.02 | KEEP: people talking: kept whole | theek | 0.88/0.78 | 0.0005/0.0009 | 3840×2160, 119.88
20260925_zve1_4949.MP4 | 0.00–6.51 | KEEP | theek | 0.96/0.95 | 0.0006/0.0009 | 3840×2160, 119.88
20260925_zve1_4953.MP4 | 0.00–4.50 | KEEP | theek | 0.79/0.75 | 0.0015/0.0033 | 3840×2160, 119.88
20260925_zve1_4955.MP4 | 0.00–12.51 | KEEP | theek | 0.92/0.88 | 0.0007/0.0014 | 3840×2160, 119.88
20260925_zve1_4958.MP4 | 0.00–13.01 | KEEP: people talking: kept whole | theek | 0.80/0.72 | 0.0004/0.0009 | 3840×2160, 119.88
20260925_zve1_4961.MP4 | 0.00–4.17 | KEEP | theek | 0.91/0.86 | 0.0010/0.0028 | 3840×2160, 119.88
20260925_zve1_4961.MP4 | 4.17–11.44 | drop: out of focus | theek (exposure zyada, focus theek) | 0.89/0.87 | 0.0012/0.0019 | 3840×2160, 119.88
20260925_zve1_4961.MP4 | 11.44–18.52 | KEEP | theek | 0.88/0.85 | 0.0011/0.0015 | 3840×2160, 119.88
20260925_zve1_4962.MP4 | 0.00–5.77 | KEEP | theek | 0.87/0.74 | 0.0005/0.0010 | 3840×2160, 119.88
20260925_zve1_4962.MP4 | 5.77–6.17 | drop: out of focus | blurry (focus hilta hai) | 0.66/0.64 | 0.0003/0.0009 | 3840×2160, 119.88
20260925_zve1_4962.MP4 | 6.17–8.01 | KEEP | theek | 0.96/0.85 | 0.0011/0.0022 | 3840×2160, 119.88
20260925_zve1_4964.MP4 | 0.00–12.01 | KEEP | theek | 0.85/0.81 | 0.0002/0.0003 | 3840×2160, 119.88
20260925_zve1_4965.MP4 | 0.00–5.51 | KEEP | theek | 0.91/0.88 | 0.0004/0.0008 | 3840×2160, 119.88
20260925_zve1_4967.MP4 | 0.00–2.10 | drop: camera moving, shaky, too short | theek | 1.09/1.07 | 0.0040/0.0060 | 3840×2160, 119.88
20260925_zve1_4967.MP4 | 2.10–4.04 | KEEP | theek | 1.00/0.95 | 0.0031/0.0039 | 3840×2160, 119.88
20260925_zve1_4967.MP4 | 4.04–4.50 | drop: camera moving, end of recording, shaky | shaky (end par ghoomna) | 0.99/0.95 | 0.0079/0.0097 | 3840×2160, 119.88
20260925_zve1_4969.MP4 | 0.00–7.11 | KEEP | theek | 1.14/1.09 | 0.0011/0.0017 | 3840×2160, 119.88
20260925_zve1_4969.MP4 | 7.11–7.51 | drop: end of recording, shaky | shaky (end ka jhatka) | 1.24/1.24 | 0.0072/0.0091 | 3840×2160, 119.88
20260925_zve1_4970.MP4 | 0.00–5.51 | KEEP | theek | 0.94/0.88 | 0.0005/0.0010 | 3840×2160, 119.88
20260925_zve1_4973.MP4 | 0.00–5.51 | KEEP | theek | 0.82/0.73 | 0.0022/0.0030 | 3840×2160, 119.88
20260925_zve1_4973.MP4 | 5.51–8.58 | drop: out of focus, too short | theek (focus ribbon se phoolon par jata hai) | 0.56/0.53 | 0.0018/0.0021 | 3840×2160, 119.88
20260925_zve1_4973.MP4 | 8.58–10.58 | KEEP | theek | 0.67/0.62 | 0.0009/0.0021 | 3840×2160, 119.88
20260925_zve1_4973.MP4 | 10.58–11.01 | drop: end of recording, shaky | shaky (end ka jhatka) | 0.80/0.75 | 0.0059/0.0076 | 3840×2160, 119.88
20260925_zve1_4975.MP4 | 0.00–1.10 | drop: out of focus, too short | theek | 0.68/0.67 | 0.0014/0.0019 | 3840×2160, 119.88
20260925_zve1_4975.MP4 | 1.10–5.51 | KEEP | theek | 0.79/0.72 | 0.0015/0.0031 | 3840×2160, 119.88
20260925_zve1_4977.MP4 | 0.00–13.85 | KEEP | theek | 0.97/0.96 | 0.0002/0.0008 | 3840×2160, 119.88
20260925_zve1_4977.MP4 | 13.85–14.01 | drop: end of recording, shaky | shaky (end ka jhatka) | 0.96/0.96 | 0.0053/0.0053 | 3840×2160, 119.88
20260925_zve1_4979.MP4 | 0.00–7.01 | KEEP | theek | 1.08/1.06 | 0.0004/0.0007 | 3840×2160, 119.88
20260925_zve1_4981.MP4 | 0.00–20.02 | KEEP | theek | 1.00/0.98 | 0.0002/0.0002 | 3840×2160, 119.88
20260925_zve1_4982.MP4 | 0.00–11.01 | KEEP | theek | 0.87/0.86 | 0.0002/0.0003 | 3840×2160, 119.88
20260925_zve1_4983.MP4 | 0.00–10.51 | KEEP | theek | 0.97/0.87 | 0.0004/0.0009 | 3840×2160, 119.88
20260925_zve1_4984.MP4 | 0.00–15.52 | KEEP | theek | 0.95/0.85 | 0.0003/0.0005 | 3840×2160, 119.88
20260925_zve1_4986.MP4 | 0.00–6.51 | KEEP | theek | 1.01/0.99 | 0.0002/0.0013 | 3840×2160, 119.88
20260925_zve1_4987.MP4 | 0.00–11.01 | KEEP | theek | 0.67/0.64 | 0.0008/0.0012 | 3840×2160, 119.88

## Summary

- **KEEP jo asal mein kharab nikle: 1 / 88.** 4794 (0.00–2.60). Do aur KEEP theek hain magar un ke andar chhota kharab tukra hai: 4794 (31.6–32.8, tez pan) aur 4815 (aakhri ~2.5 s, samne phool).
- **drop jo asal mein theek the: 14 / 28.** Un mein se 2 sirf aadhe theek hain: 4790 (~3.0–8.31) aur 4794 (14.55–~22.5). 5 hisse 1 s se chhote hain, un ka nuqsan kam hai.
- Sab se bara nuqsan (1 s ya zyada): 4789 (5.77–7.17), 4790 (0.00–8.31), 4790 (20.52–21.86), 4794 (14.55–25.56), 4880 (0.00–4.74), 4961 (4.17–11.44), 4967 (0.00–2.10), 4973 (5.51–8.58), 4975 (0.00–1.10).

### Numbers ki range

| Group | Hisse | focus median | focus worst | shake median | shake worst |
|---|---|---|---|---|---|
| Ghalat KEEP | 1 | 0.67–0.67 | 0.54–0.54 | 0.0065–0.0065 | 0.0123–0.0123 |
| Ghalat drop: "out of focus" ke sath | 7 | 0.56–0.91 | 0.53–0.90 | 0.0005–0.0029 | 0.0007–0.0101 |
| Ghalat drop: shake, camera ya start | 7 | 0.69–1.09 | 0.61–1.07 | 0.0028–0.0051 | 0.0039–0.0062 |
| Sahi drop | 14 | 0.55–1.24 | 0.48–1.24 | 0.0003–0.0091 | 0.0009–0.0243 |
| Sahi KEEP | 87 | 0.67–1.14 | 0.62–1.09 | 0.0002–0.0031 | 0.0002–0.0074 |

### Matlab

1. **"Out of focus" ka purana relative check ghalat hai.** 4880 (0.00–4.74), 4924 (0.00–0.57) aur 4961 (4.17–11.44) mein focus median 0.85–0.91 hai, yani 0.54 ki limit se bohat upar, aur picture saaf hai. Code ke mutabiq ye naye detail check se nahi, purane `sharpS < p90 * 0.5` se girte hain: jab camera door hota hai to frame mein zyada bareek cheezein aati hain aur kareeb wala shot us ke muqable mein "dhundla" lagta hai. Tajweez: jahan detail number maujood ho wahan ye purana check na lagayein.
2. **Naram cheezon par focus number kam aata hai.** Phoolon wale saaf shots 4973 (5.51–8.58) aur 4975 (0.00–1.10) ka median 0.56 aur 0.68 hai. Asli dhundla 4819 (9.84–12.38) 0.55 hai. Yani 0.55 ke aas paas sirf is number se faisla nahi ho sakta. (4975 ka 0.68 limit se upar hai, woh ghaliban point 1 wale purane check se gira.)
3. **Shake 0.0045 ki limit smooth haath wale moves par sakht hai.** Theek hisse 4789 (5.77–7.17), 4817 ka end, 4818 (9.18–9.64) aur 4967 (0.00–2.10) ka shake median 0.0040–0.0051, worst 0.0053–0.0062 hai. Saaf kharab pans (4787, 4789 ka end, 4794, 4819) ka worst 0.0096–0.0243 hai. Magar chhote end ke jhatke (4790, 4977, 4818 ka end) bhi worst 0.0053–0.0056 par hain, is liye limit barhane se woh bach jayenge. Unhein "end of recording" ka rule alag se pakar sakta hai.
4. **"Camera moving" abhi bhi theek moves girata hai:** 4790 (20.52–21.86) shake median 0.0029, saaf aur smooth. Glide ki limit 0.0035 hai, is ka worst 0.0040 hai.
5. **"Talking" clips mein 2.5 s se chhote kharab tukre bach jate hain:** 4794 (0.00–2.60) shake 0.0065/0.0123 hone ke bawajood KEEP hai. Ulta, lambay kharab tukre ke sath achha hissa bhi girta hai: 4794 (14.55–25.56) mein ~8 s ka saaf signing shot.

## Fix ke baad

Upar ki table fix se pehle ki hai. Isi 77 clips par dobara chalaya: KEEP 978 s se 1013 s, 12 clips badle, 65 waise hi rahe.

- 14 ghalat drops mein se 11 ab bachte hain (4790 ka shuru sirf 4.30 se, us mein 5.71–6.57 ab bhi girta hai).
- Ab bhi ghalat girte hain: 4973 (5.51–8.58) aur 4975 (0.00–1.10), naram phool (point 2); 4817 ke aakhri 0.33 s.
- Ab bhi ghalat bachta hai: 4794 (0.00–2.80), 2.5 s wala rule. Naya kamzor KEEP: 4789 (0.77–1.77), shuru mein zyada roshan.
