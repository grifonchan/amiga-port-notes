# Regole comuni a tutti i port Amiga

Questo file è importato dal `~/.claude/CLAUDE.md` globale di ogni PC
(`@/percorso/di/amiga-port-notes/CLAUDE.md`): vale per ogni progetto. Le
cose di un solo gioco stanno nel CLAUDE.md del suo repository. Si aggiorna
qui, si fa commit e push, e sull'altro PC un `git pull`
(repository privato `grifonchan/amiga-port-notes`).

## Lavoro

- Rispondere in italiano.
- **Commit solo quando l'utente lo chiede.** Un "committa e prosegui"
  passato non copre il lavoro dopo: lasciare le modifiche nel working tree
  e dire cosa non è committato.
- **Mai cicli d'attesa con `pgrep -f` / `pkill -f`** (`until ! pgrep -f
  "run.py x"; do sleep 5; done`): il testo cercato compare anche nella riga
  di comando della shell che esegue il ciclo, che trova sempre sé stessa e
  resta appesa per ore. Per aspettare un lavoro: `run_in_background` e la
  notifica di fine; oppure `while kill -0 PID` su un pid salvato; oppure
  `pgrep -x` sul nome esatto. Lo blocca l'hook `hooks/no_pgrep_loop.sh`
  (su ogni PC: `bash hooks/installa.sh` dopo il `git pull`).
- **Mai `rm` su percorsi costruiti da variabili** (`rm -f $S/*.png`: con la
  variabile vuota diventa `/*.png`). Per catture ripetute scrivere in una
  cartella nuova; se serve davvero cancellare, percorso assoluto letterale
  (o `${S:?}`) dopo aver guardato il bersaglio.
- **Mai chiudere l'Amiberry dell'utente**: può girare un altro progetto. Le
  prove usano un Amiberry headless proprio (un Xvfb privato, il suo pid in
  un file), e si chiude solo quello.
- **I dati presi dalla ROM non si committano mai** (grafica, suono, mappe,
  tabelle, catture, save state): vanno in `build/` o nelle cartelle del
  disco di prova, escluse da git. Nemmeno le ROM e il Kickstart.
- **La logica di gioco si riscrive, non si traduce**: si studia il
  comportamento dell'arcade (MAME, catture, e anche leggere la routine
  originale disassemblata per capire cosa fa), lo si scrive in una
  specifica di comportamento, e il codice 68020 si scrive dalla specifica.
  Mai tradurre il codice originale istruzione per istruzione. La grafica e
  il suono vengono dalla ROM dell'utente, convertiti sul PC (i colori si
  possono cambiare dove l'Amiga lo chiede). Un progetto può decidere
  diversamente nel suo CLAUDE.md.
- Le stime di cicli sono a tavolino finché un prototipo non le misura.
- **Il kit per l'utente finale (che crea i dati dalla sua ROM) si fa solo per PC**
  (Linux, Windows): un kit che gira sull'Amiga è infattibile, il suono emulato
  (Z80 + FM) chiede più di un giorno di calcolo anche su un PiStorm (vedi
  `amiga-port-lessons.md` 11f). Abbandonato in Psychic 5 il 09-12-2026.

## I due PC

- **Questo PC** (dove girano le sessioni di sviluppo e le prove headless):
  progetti in `/home/griffon/Claude/`.
- **192.168.1.10**: il PC dove l'utente gioca e prova; shell remota **fish**
  (per i comandi via ssh usare `bash -c "..."`); progetti in
  `/mnt/SSD_1Tb/Claude/`; disco condiviso per l'Amiberry in
  `/mnt/Giochi/AmigaShare/` (le build normali di un progetto ci vanno
  copiate da uno script di deploy, senza `--delete`). L'utente può mettere lì
  i save state di MAME (`.sta`).

## Lezioni tecniche

Prima di lavorare su display, copper, blitter, suono, tempi PAL / NTSC,
presa e restituzione della macchina, avvio e uscita da Workbench, Amiberry o
MAME, leggere `amiga-port-lessons.md` in questa cartella (le lezioni del port
di Psychic 5, repository `vibechic5`, ramo `v2-proto`). Le scoperte generali
nuove si aggiungono lì; quelle di un solo gioco nel CLAUDE.md del progetto.
