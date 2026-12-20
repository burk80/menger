# Menger på Proxmox — körplan

Ja, nästa steg är Proxmox-maskinen (Ryzen 9, 32 GB RAM, 1 TB NVMe).
Skälet är enkelt: här är framåtpasset diskbundet (~0,08 tok/s bf16,
0,18–0,24 tok/s packat) för att expertcachen inte ryms i RAM.
På din maskin ryms hela modellen i RAM — bf16-experterna är
~12,9 GB, packade på 8 bitar ~6,4 GB — så flaskhalsen blir CPU,
och trainlog i stor skala (tiotusentals tokens) blir en nattkörning
i stället för en vecka.

Målet med körningarna: gå från "riktning, 55 tokens" till bevis —
guvernör tränad och utvärderad på tiotusentals riktiga tokens,
med uppmätt tok/s per nivå mot Colibri-baslinjen ~45 tok/s.

## 1. Vad som installeras

I en Debian-VM/LXC på Proxmox (det du redan kör Colibri i går bra;
ge den minst 24 GB RAM och så många kärnor du kan avvara):

```sh
# Rust (minimal profil räcker, ~600 MB)
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
source "$HOME/.cargo/env"

# Koden: tarballen är 159 KB, inga externa crates, bygger offline
tar -xzf menger-bitplane-rust-kod.tar.gz
cd menger-bitplane-rust
cargo build --release
cargo test --release        # ska ge 99/99 gröna
```

Portabilitet kontrollerad 2026-12-20: inga hårdkodade sökvägar i
koden. Data läses relativt arbetskatalogen (`data/...`), så kör
alltid från projektmappen. Två miljövariabler styr resten:

- `OLMOE_CACHE` — var modellcachen ligger (standard
  `data/olmoe-full-cache`). Sätt den till NVMe-sökväg om du vill
  ha cachen utanför projektmappen.
- `OLMOE_EXPERT_CACHE_MB` — RAM-cache för experter. Standard
  2560 MB är för litet; på 32 GB-maskinen: sätt **20000** så hela
  bf16-modellen ryms resident. Det är den enskilt viktigaste
  inställningen.

```sh
export OLMOE_EXPERT_CACHE_MB=20000
# export OLMOE_CACHE=/mnt/nvme/olmoe-cache   # om du vill flytta cachen
```

En känd begränsning att mäta innan den ändras: matvec-trådarna är
kapade till 4 (`threads.min(4)` i `src/olmoe.rs`). På Ryzen 9 kan
det vara flaskhalsen efter RAM-cachen. Mät först (uppgift 2),
höj sedan taket och mät igen — en rad att ändra.

## 2. Modellcachen — flytta eller hämta på nytt?

Cachen här är ~19 GB: `tensors/` 13 GB (bf16-vikterna),
`packed/` 6,2 GB (härledda bitplane-paket), resten småfiler
(tokenizer, config, headers, trainloggar).

Snålast, i ordning:

1. **Hämta på nytt via koden själv.** Koden hämtar on-demand med
   HTTP Range från Hugging Face (allenai/OLMoE-1B-7B-0924,
   Apache 2.0, inget konto). Vid stor trainlog rör den ändå
   ~978 av 1024 experter, så räkna med ~13 GB nedladdat första
   körningen, sedan ingenting. `packed/` regenereras lokalt.
   Detta är enklast om hemmabandbredden är okej.
2. **rsync bara `tensors/` + småfilerna** (~13 GB) om du har
   åtkomst hit, hoppa över `packed/` (6,2 GB härlett, byggs om).
   Vinner bara om länken hit är snabbare än Hugging Face.

Oavsett väg: ~13 GB överföring en gång, ~20 GB disk på NVMe.
Ta med `data/olmoe-full-cache/trainlog-combined.csv` (944 KB)
om du rsyncar — nattens 55 tokens är startdata, även om den
snart drunknar i den nya.

## 3. Uppgifterna, i ordning

### Uppgift 0 — verifiera på nya maskinen (15 min)

```sh
cargo test --release
cargo run --release -- olmoe verify
cargo run --release -- olmoe generate --bits bf16 --max-new 16 "The theory of relativity states that"
```

Svarar på: bygger och räknar koden rätt på din hårdvara?
`verify` ska reproducera referensens första 16 tokens exakt,
samma som här. Gör inte resten om detta inte stämmer.

### Uppgift 1 — pilot + hastighetsmätning (30–60 min)

Kör trainlog på ~500 tokens riktig text och mät tok/s per nivå
(utdata skriver det per nivå). Detta kalibrerar alla
tidsuppskattningar nedan och avslöjar om trådtaket (4) eller
något annat bromsar.

```sh
cargo run --release -- olmoe trainlog --file pilot.txt --out pilot.csv \
  --verified-reference "olmoe verify <datum>, referenstokens exakt"
cargo run --release -- bench
```

(`pilot.txt` = en textfil med ~500 tokens riktig text.)

Jämför också tok/s mot Colibri-baslinjen ~45 tok/s — men ärligt:
det är annan modell och annan kvantisering, så det är en
storleksordning, inte ett rättvist race. Det rättvisa talet är
relativ kostnad per nivå inom samma motor.

### Uppgift 2 — kodändringen före storkörningen: KLAR 2026-12-20

Gjort här, ingår i tarballen, 99/99 tester gröna:

- `--file text.txt` läser kalibreringstext ur fil (tokeniseras hel).
- `--seq-len 512` (standard) delar i sekvenser med eget `seq_id`
  och färsk KV-cache per sekvens.
- Rader skrivs och fsync:as sekvens för sekvens, med framsteg och
  tidsuppskattning per sekvens i utdata.
- `--resume` hoppar över kompletta sekvenser i utfilen,
  ofullständiga (inkl. avklippt sista rad efter krasch) körs om.
  Fingeravtryck av text + seq-len i metadata gör att resume
  vägrar om texten eller `--seq-len` ändrats — byt då `--out`.
- Utan `--resume` skrivs utfilen över.

### Uppgift 3 — trainlog i stor skala (en natt)

Kalibreringstext: OLMoE är engelsk, så huvuddelen engelska med
blandning — faktatext, dialog, kod — plus en separat svensk
skiva för att se om guvernören överför mellan språk. Förslag:
20 000 tokens engelska + 5 000 svenska, i 512-tokensekvenser.
Varje token körs på 5 nivåer (bf16/8/6/4/2, teacher forcing),
så det är 125 000 tokenpass.

Tid: beror helt på pilotens tok/s. Formel: tokens ×
(1/bf16 + 1/8b + 1/6b + 1/4b + 1/2b) sekunder. Exempel: om
bf16 ger 2 tok/s och packat 3–6 tok/s landar 25 000 tokens på
~6–8 timmar. Ger bf16 5 tok/s: ~3 timmar. Kör över natten,
loggen är CSV och växer sekvens för sekvens (med resume).

Exakta kommandon (engelska och svenska i separata filer/loggar,
så guvernörens språköverföring kan mätas på svenska loggen som
ren testmängd):

```sh
export OLMOE_EXPERT_CACHE_MB=20000
cargo run --release -- olmoe trainlog \
  --file kalibrering-engelska.txt --out trainlog-engelska.csv \
  --seq-len 512 \
  --verified-reference "olmoe verify <datum>, referenstokens exakt"
cargo run --release -- olmoe trainlog \
  --file kalibrering-svenska.txt --out trainlog-svenska.csv \
  --seq-len 512 \
  --verified-reference "olmoe verify <datum>, referenstokens exakt"
# Avbruten? Lägg till --resume på samma kommando, inget annat ändras.
```

Svarar på: KL-kurvan per nivå på riktig text i stor skala,
hur ofta topp-1 ändras per nivå, och ger guvernören
tränings-/testdata med riktiga router- och logit-signaler —
det som saknas för bevis i stället för riktning.

### Uppgift 4 — guvernörträning och utvärdering (minuter)

```sh
cargo run --release --example instrument_loop -- trainlog-stor.csv
cargo run --release --example instrument_loop -- trainlog-stor.csv --kl-threshold 0.005
cargo run --release --example instrument_loop -- trainlog-stor.csv --kl-threshold 0.05
```

Svep KL-tröskeln (0,005 / 0,01 / 0,05) och epsilon (0,01–0,05).
Svarar på: slår guvernören bästa fasta nivå i KL per relativ
kostnad på tusentals testtokens, var ligger ratten
snabb/balanserad/exakt, och är sannolikheterna kalibrerade
(Brier/ECE)? Det är huvudresultatet för forumet.

### Uppgift 5 — generation och perplexitet per nivå (1–2 timmar)

```sh
for b in bf16 8 6 4 2; do
  cargo run --release -- olmoe generate --bits $b --max-new 100 "<prompt>"
done
cargo run --release -- olmoe ppl "<längre text>"
```

Svarar på: hur ser texten faktiskt ut per nivå (inte bara KL),
och perplexitetsskillnaden. 4 bitar var cosinus 0,995 på
vikterna men KL 0,33 — syns det i texten? Det avgör om
guvernörens arbetspunkt är 4 eller 6 bitar.

### Uppgift 6 — efteråt, i prioritetsordning

1. Per-expert-zoom i stället för fast nivå för alla experter
   (guvernören styr live i framåtpasset).
2. Kalibrerad packning i stället för pack_fast i motorn.
3. Samma mätning på din Colibri-modell — kräver att den har
   bf16/f16-master, annars ingen referens (öppen fråga sedan
   natten).
4. Trådtaket 4 → fler, om piloten visar CPU-bundenhet.

## 4. Vad resultaten ska svara på, sammanfattat

- Är guvernör + bitplan bättre än fast precision, mätt i KL per
  byte, på tiotusentals riktiga tokens? (uppgift 3+4)
- Var är arbetspunkten: räcker 4 bitar med zoom till 6, eller
  är 6 golvet? (uppgift 3+5)
- Vad kostar det i tok/s på riktig hårdvara, per nivå, mot
  Colibri-baslinjen som storleksordning? (uppgift 1)
- Överför guvernören mellan engelska och svenska? (uppgift 3)

## Beslut som är dina

- Kalibreringstext: förslaget ovan, eller egen text du litar på?
- ~~Kodändringen i uppgift 2~~ — klar 2026-12-20, ingår i tarballen.
- Cache-väg: hämta på nytt från Hugging Face (enklast) eller
  rsync härifrån?
- Beslutsenhet per expert eller per lager — storkörningen loggar
  per lager i dag; per expert kräver uppgift 6.1 först.
