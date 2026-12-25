# Tasan! AI (Cloudflare Worker)

Tasan!-sovelluksen oma Claude-palvelu kuvasta tapahtumaksi -toimintoon. Pohjana on CalendropAI:n Worker, mutta palvelulla on oma nimi, oma sovellusavain ja oma Anthropic-avain, joten kulut ja käyttörajat eivät sekoitu CalendropAI:hin.

Puhelin lukee kuvan tekstin itse (Apple Vision) ja lähettää vain tekstin. Palvelu kysyy Claudelta tapahtumat ja palauttaa jokaiselle lisäksi:

- `areaKind`: perheen osa-alue (`clothing`, `school`, `hobbies`, `parties`, `holidays` tai `other`)
- `preparation`: mitä pitää tehdä tai ottaa mukaan etukäteen, jos lähde kertoo sen

Vastaus on muuten sama kuin CalendropAI:ssä (`events[]` ja `event`).

`POST /extract-homework` lukee samanlaisesta pyynnöstä (`ocrText`, `deviceContext`) läksyt ja kokeet: `items[]`, joissa `kind` (`homework` tai `exam`), `subject`, `description`, `assignedDate` ja `dueDate` (`YYYY-MM-DD` tai `null`). Tyhjä lista on kelvollinen vastaus. Uusi reitti tulee käyttöön, kun palvelu julkaistaan uudelleen (`npx wrangler deploy`).

`POST /extract-items` lukee sanellusta tai kuvan tekstistä (`ocrText`, `deviceContext`, `source`: `voice`, `photo` tai `text`, valinnainen `kinds`: `events`, `tasks`, `shopping`) tapahtumat, tehtävät ja ostokset: `events[]` (`title`, `date`, `startTime`, `endTime`, `location`, `notes`, `areaKind`, `preparation`, `person`), `tasks[]` (`title`, `dueDate`, `dueTime`, `notes`, `areaKind`, `person`) ja `shopping[]` (merkkijonoja). `person` on tekstissä mainittu nimi perusmuodossa tai `@me`. Kuvalle sovellus pyytää vain tehtävät ja ostokset, koska tapahtumat tulevat `/extract-event`-reitiltä.

Versiosta 1.4 alkaen `kinds` voi sisältää myös `facts`, jolloin vastauksessa on `facts[]` (`kind`: `routine`, `preference`, `diet` tai `other`, `text`, `person`): pysyvät asiat, jotka puhuja haluaa Tasanin muistavan ("Eetu on allerginen pähkinöille"). Ilman `kinds`-kenttää faktoja ei palauteta, joten vanhat sovellusversiot toimivat ennallaan.

`POST /suggest-prep` (1.4) ottaa tulevat menot `events[]` (`id`, `title`, `date`, `time`, `daysLeft`, `area`, `location`, `notes`, `child`: `label`, `age`, `clothingSize`, `shoeSize`, `schoolClass`), perheen muistin `memory[]` (`kind`, `about`, `text`), jo olemassa olevat tehtävät `existing[]` sekä `language` ja `today`, ja palauttaa `suggestions[]` (`eventId`, `title`, `detail`, `daysBefore`, `reason`), enintään kaksi menoa kohden. Sovellus lähettää lapset tunnisteina ("Lapsi 1") ilman nimiä. Tyhjä lista on kelvollinen vastaus.

`POST /split-task` ottaa 1.4:stä alkaen myös `memory[]` (merkkijonoja), joka kertoo perheen muistista tehtävään liittyvät asiat, kuten allergiat.

Versiosta 1.5 alkaen vuodettoman päivämäärän alku, joka on mennyt alle 45 päivää sitten (esim. jo alkanut joululoma), pysyy kuluvassa vuodessa eikä siirry ensi vuoteen.

`POST /extract-timetable` lukee lukujärjestyksen: `ocrText` on kuvan tekstirivit sijainteineen (`x=… y=… w=… h=… | teksti`), ja vastaus on `lessons[]` (`weekday` 1–7, `startTime`, `endTime`, `subject`, `room`). Molemmat uudet reitit tulevat käyttöön, kun palvelu julkaistaan uudelleen (`npx wrangler deploy`).

`POST /homework-help` ottaa `homework` (`kind`, `subject`, `text`, `daysLeft`, `grade`) ja `deviceContext`, ja palauttaa `help`: `summary`, `parentTips[]`, `studyPlan[]` (`dayOffset`, `task`, vain kokeelle) ja `practiceQuestions[]`. Vastaus on sovelluksen kielellä (`deviceContext.appLanguage`).

## Käyttöönotto

```
cd Worker
npm install
npx wrangler login
npx wrangler deploy
npx wrangler secret put CLAUDE_API_KEY   # Anthropic Console > API Keys, oma avain Tasanille
npx wrangler secret put APP_KEY          # sama arvo kuin TASAN_AI_KEY Config/Tasan.xcconfigissa
```

APP_KEY:n arvo tällä hetkellä: `9f21e0b73bf138fa8b5a1e12daba6e88a4fce637cbe497a4`

Deploy antaa osoitteen `https://tasan-ai.<aliverkkotunnus>.workers.dev`. Jos se ei ole `tasan-ai.jussi-9cc.workers.dev`, vaihda `TASAN_AI_HOST` tiedostossa `Config/Tasan.xcconfig`.

Tarkistus: `curl https://tasan-ai.jussi-9cc.workers.dev/health`

## Malli

`wrangler.jsonc`:ssä `CLAUDE_MODEL = claude-haiku-5-5`, sama kuin CalendropAI:ssä: nopea ja edullinen tähän poimintaan. Mallin voi vaihtaa (esim. `claude-sonnet-5-5`) muuttamalla arvoa ja ajamalla `npx wrangler deploy`.

## Kehitys

```
npm test          # testit ilman verkkoa, Claude korvattu valevastauksella
npx wrangler dev  # paikallinen palvelin, tarvitsee .dev.vars-tiedoston (CLAUDE_API_KEY, APP_KEY)
```
