# Instrukcja, wersja 4.1

Cykliczne kopie wszystkich baz jednej instancji MS SQL: pełne i różnicowe, ze skryptami odtworzenia po każdym biegu.

## Wymagania

- Windows z PowerShell 5.1; skrypt działa na tym samym komputerze co SQL Server.
- SQL Server także w edycji Express. Sprawdzone na 2019 Express (15.0.2000.5).
- sqlcmd i SQL Agent nie są potrzebne do robienia kopii.

## Instalacja

1. Skopiuj `przyklad.psd1` do `C:\ProgramData\mssql-kopie\INSERTGT.psd1` i popraw ustawienia.
   Nazwa pliku to nazwa konfiguracji. Druga instancja = drugi plik.
2. PowerShell jako administrator, w folderze ze skryptami:

   ```powershell
   powershell -ExecutionPolicy Bypass -File .\instaluj.ps1 -Konfiguracja INSERTGT -Godzina 20:00
   ```

   Różnicowe co 2 godziny od 10:00 do 20:00: `-Godzina 10:00 -CoIleGodzin 2 -PrzezGodzin 10`.
   Gdy folder kopii już istnieje, a on albo coś w środku jest dostępne dla innych kont lub do nich należy, instalator odmówi. `-PrawaFolderow Zabezpiecz`
   ogranicza dostęp do całej zawartości do administratorów, SYSTEM i usługi SQL, `Zostaw` nikomu nie odbiera dostępu,
   dodaje tylko prawa administratorom, SYSTEM i usłudze SQL. Najprościej wskazać nowy folder.
   Błąd ustawiania praw zatrzymuje instalację. Dowiązanie do innego folderu w środku też, z wyjątkiem trybu `Zostaw`, który zawartości nie sprawdza.
3. Administrator SQL uruchamia `C:\Program Files\mssql-kopie\uprawnienia.sql`.
4. Sprawdź prawa (jako administrator Windows i SQL): `sprawdz-prawa.ps1`, opis w części „Prawa”.
5. Uruchom zadanie `\mssql-kopie\kopia INSERTGT` w Harmonogramie i sprawdź `STAN.json`.

**Gdy obcy program robi własne pełne kopie**, ustaw `Tryb = 'tylko-pelne'`, dopóki go nie wyłączysz. Inaczej każda
jego kopia przestawi punkt odniesienia i zamiast różnicowej powstanie pełna z ostrzeżeniem.

## Wynik biegu

| kod | znaczenie |
|---|---|
| 0 | wszystkie bazy mają nową, sprawdzoną kopię |
| 1 | jak wyżej, ale są ostrzeżenia (także: baza OFFLINE) |
| 2 | co najmniej jedna baza bez nowej kopii |
| 3 | bieg się nie odbył albo został przerwany |

Kod 1 obejmuje też nieudaną planową pełną, gdy w zamian powstała różnicowa. `STAN.json` z `WToku = true` i dawną datą `Start` oznacza
bieg przerwany z zewnątrz.

Szczegóły: `STAN.json` w folderze kopii, dziennik w `C:\ProgramData\mssql-kopie\dziennik`, Dziennik zdarzeń Windows
(Aplikacja, źródło `mssql-kopie`, identyfikator 100 + kod).

## Odtwarzanie

### Najprościej: kliknięcie

| co | plik |
|---|---|
| wszystkie bazy albo wybrane | `ODTWORZ-WSZYSTKO.bat` w folderze kopii instancji i w głównym folderze archiwum |
| jedna baza | `ODTWORZ.bat` w `<baza>\<data>` |

**Po ataku ransomware** nie uruchamiaj niczego z folderu kopii, który był podłączony w czasie ataku: wirus mógł podmienić także te pliki.
Na czystym komputerze pobierz ten pakiet ze strony projektu na GitHubie, rozpakuj na serwerze i przeciągnij folder kopii na
`ODTWORZ-Z-FOLDERU.bat` z pakietu. Z folderu kopii czytane są wtedy tylko opisy i pliki `.bak`. Klikać pliki wprost z folderu kopii
można, gdy dysk z nimi był odłączony przed atakiem. Warto trzymać pakiet na odłączonym nośniku.

Kliknij dwa razy na serwerze SQL i zatwierdź okno Windows. Program pokaże, gdzie mają leżeć kopie i bazy, których folderów brakuje
i z kiedy są kopie. Potem pyta, co zrobić: przywrócić brakujące bazy, zrobić próbę obok (`_PROBA`) albo nadpisać. Nadpisanie wymaga
wpisania potwierdzenia. Błąd jednej bazy nie zatrzymuje pozostałych.

Nadpisanie: program odtwarza bazę obok pod nazwą tymczasową, sprawdza ją (`CHECKDB`) i dopiero wtedy usuwa dawną i zmienia nazwę
nowej. Gdy kopia jest zła, dawna baza zostaje bez zmian.
Gdy podmiana się przerwie, dane są w bazie `<nazwa>_NOWA_<znaki>`, a komunikat podaje polecenie zmiany nazwy. Potrzeba miejsca na drugą bazę.

Kod wyjścia: 0 wszystko przywrócone, 1 przywrócone, ale coś w starszym stanie (nowsza kopia jest
uszkodzona albo znikła) lub archiwum nie ma czytelnego `spis.csv`, 2 czegoś nie
przywrócono (także bazy bez dobrej kopii), 3 nic nie zrobiono. Podsumowanie wymienia każdą taką bazę.

- Działa bez zainstalowanego pakietu i z przeniesionego folderu, także na nowym serwerze. Potrzebny jest lokalny dysk i SQL Server
  w tej samej lub nowszej wersji.
- Obok leży `CZYTAJ-TO.txt`: kroki, foldery kopii i baz, lista baz z datami.
- Gdy dawnego folderu baz nie ma, baza trafia do domyślnego folderu danych SQL. Pliku, który już leży na miejscu, program nigdy
  nie zastępuje: baza dostaje wtedy pliki o nowych nazwach.
- Gdy serwer nie odróżnia nazw dwóch baz (np. `Firma` i `firma`), program żadnej z nich nie rusza.
- Logowanie: konto Windows, a gdy nie jest administratorem SQL, hasło `sa`. Hasło nie jest zapisywane.
- Gdy usługa SQL nie może odczytać kopii, program nadaje jej prawo odczytu tego folderu.
- Z archiwum bierze najnowszy wpis każdej bazy. Starszy: `restore.sql` w folderze wpisu.
- Kopie na dysku tego samego serwera nie chronią przed zaszyfrowaniem serwera. Potrzebne jest archiwum na odłączanym dysku.

### Skrypty SQL

Skrypty uruchamia administrator SQL w SSMS albo przez sqlcmd. Każdy skrypt jest jednym wsadem: uruchamiaj całość.

| co | skrypt |
|---|---|
| jedna baza | `<baza>\<data>\restore.sql` |
| próba obok produkcji | `<baza>\<data>\restore-proba.sql`, powstaje `<baza>_PROBA` |
| wszystkie bazy | `restoreall.sql` |
| serwer postawiony od nowa | po pierwszym biegu `restoreall-brakujace.sql`: bazy, których nie ma, a są ich kopie |
| inny dzień, nazwa, miejsce | `gensql.ps1`, przykład niżej |

- Inna nazwa bazy w `gensql.ps1` wymaga `-Folder`. Bez niego skrypt odmawia, bo wskazywałby pliki oryginalnej bazy.
- Gdy baza istnieje albo na miejscu leżą jej pliki (np. odłączonej), skrypt odmawia. Żeby nadpisać, zmień na górze `@nadpisz bit = 0` na `1`.
- Każda baza jest otwierana dopiero po odtworzeniu pełnej i różnicowej. Gdy odtwarzanie przerwie się w trakcie, zostaje w stanie RESTORING.
  Gdy nie zdążyło się zacząć (np. brak pliku pełnej), dotychczasowa baza zostaje bez zmian. W obu przypadkach skrypt kończy się błędem
  z jej nazwą: popraw przyczynę i uruchom ponownie z `@nadpisz bit = 1`. Świadome otwarcie starszego stanu: `gensql.ps1` z `-Data`.
- Nie uruchamiaj starych skryptów `setrecovery*.sql` z wersji 3.5. Otwierają bazy bez sprawdzenia, czy odtworzenie się udało. Usuń je ręcznie, wersja 4.0 ich nie kasuje.
- Data w `gensql.ps1` tylko w postaci rok-miesiąc-dzień, można dodać godzinę: `2026-12-30 14:00`.
- Inny serwer, inne dyski: wpisz folder w `@folder`. Musi istnieć, a usługa SQL musi mieć tam prawo zapisu.
- Przy sqlcmd dodaj `-x`. Bez tego nazwa bazy zawierająca `$(...)` byłaby czytana jako zmienna.
- Baz z nazwą kończącą się na `_PROBA` bieg nie kopiuje i za każdym razem o tym ostrzega (kod 1), chyba że baza jest w `Pomin`. Po próbie usuń taką bazę.
- `master` i `msdb` mają kopie, ale nie mają skryptu: ich odtwarzanie opisuje
  [Microsoft](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/restore-the-master-database-transact-sql).
- Na nowym serwerze loginy SQL trzeba założyć osobno: są w `master`, nie w kopiach baz.

```powershell
& 'C:\Program Files\mssql-kopie\gensql.ps1' -Konfiguracja INSERTGT -Baza FIRMA -Data 2026-12-28 -JakoNazwa FIRMA_STARA -Folder D:\proba-sql
```

## Retencja

- Zostaje `Komplety` ostatnich kompletów (pełna i jej różnicowe). Kasowanie dopiero po sprawdzeniu nowej pełnej
  i kompletów, które mają zastąpić kasowany. Gdy któryś jest uszkodzony, starszy zostaje, a bieg ostrzega.
- Dodatkowo zawsze zostaje historia `HistoriaDni` wstecz. Gdy pełna powstaje co noc (obcy program, `tylko-pelne`, bazy systemowe),
  oznacza to około 8 pełnych każdej bazy: policz miejsce albo zmniejsz ustawienie.
- Baza, która zniknęła z serwera, i dawna baza zastąpiona inną o tej samej nazwie: kopie zostają, a bieg podaje gotowe
  polecenie przeniesienia do archiwum.
- Skrypt kasuje tylko kopie z opisu kompletu (`komplet.json`) i własne pliki pomocnicze. Gdy w folderze leży coś obcego, folder zostaje.
- Kopia `.bak`, której nie ma w opisie, np. po zaniku zasilania, nigdy nie jest kasowana. Zostaje razem z opisem, a każdy bieg ostrzega
  (co najmniej kod 1), także gdy bazy nie ma już na serwerze. Sprawdź taką kopię, potem usuń albo przenieś cały folder.

## Archiwum nieużywanych baz

Skrypt niczego z archiwum nie kasuje. Każdy wpis: `kopia.zip`, `kopia.json`, `restore.sql`; spis w `spis.csv`.

### Dysk archiwum

Archiwum może leżeć na dysku wspólnym z innymi danymi i nie musi być stale podłączone. W `Archiwum` podaj własny folder,
np. `E:\archiwum-sql`; całego dysku skrypt nie przyjmie. Przy podłączonym dysku, raz, jako administrator:

```powershell
& 'C:\Program Files\mssql-kopie\archiwum.ps1' -Konfiguracja INSERTGT -Zaloz
```

- `-Zaloz` tworzy folder ze znacznikiem `mssql-kopie-archiwum.json`. W niepustym, cudzym folderze odmawia. Skrypt pisze tylko w folderze ze znacznikiem.
- Główny dysk odłączony albo inny dysk pod tą samą literą: `-Dodaj` odmawia, zadanie `archiwum` zgłasza ostrzeżenie (kod 1) i odkłada kontrolę.
  Zwykłe kopie działają dalej.
- Na dysku NTFS folder widzą tylko administratorzy i SYSTEM, dlatego polecenia archiwum uruchamiaj jako administrator.

### Drugie miejsce (opcja)

`ArchiwumDrugie` puste = archiwum w jednym miejscu, bez ostrzeżeń. Jeden dysk to jedna kopia.
Drugie miejsce można dodać w dowolnej chwili: wpisz folder w konfiguracji, podłącz dysk i uruchom kolejno `-Zaloz` i `-Uzupelnij`.
`-Uzupelnij` dopisuje brakujące wpisy, a potem sprawdza wszystkie w obu miejscach: opis, skrypt i zawartość ZIP. Zadanie `archiwum` co sobotę
dopisuje brakujące, a pełną kontrolę robi co 28 dni. Kod 0 znaczy, że archiwum jest w porządku. **Nie jest zgodą na usunięcie kompletu**:
tę daje tylko `-SprawdzKomplet`, niżej.

- Drugie miejsce odłączone: nowa baza trafia do głównego, a skrypt ostrzega (kod 1). Nie usuwaj wtedy bazy ani jej kompletów.
- Kopia w drugim miejscu uszkodzona albo niepełna: `-Uzupelnij` kończy się kodem 2 i wskazuje folder. Przenieś go w inne miejsce i uruchom `-Uzupelnij` jeszcze raz.
- Data kontroli zapisuje się tylko wtedy, gdy sprawdzono wszystkie miejsca z konfiguracji.
- Awaria głównego dysku: wpisz drugie miejsce jako `Archiwum`, nowy dysk jako `ArchiwumDrugie`, potem `-Zaloz` i `-Uzupelnij`.

```powershell
& 'C:\Program Files\mssql-kopie\archiwum.ps1' -Konfiguracja INSERTGT -Dodaj FIRMA -Firma 'Pełna nazwa firmy'
& 'C:\Program Files\mssql-kopie\archiwum.ps1' -Konfiguracja INSERTGT -Lista
& 'C:\Program Files\mssql-kopie\archiwum.ps1' -Konfiguracja INSERTGT -Sprawdz
& 'C:\Program Files\mssql-kopie\archiwum.ps1' -Konfiguracja INSERTGT -Proba FIRMA
```

### Zanim ręcznie usuniesz komplet

```powershell
& 'C:\Program Files\mssql-kopie\archiwum.ps1' -Konfiguracja INSERTGT -SprawdzKomplet 'D:\kopie-sql\SERWER_INSERTGT\FIRMA\2026-12-28_220000'
```

- Tylko to polecenie mówi, że komplet można usunąć (kod 0). Sprawdza w tej chwili wszystkie miejsca archiwum i porównuje sumy plików kompletu
  z zawartością ZIP. Gdy coś się nie zgadza, dysk jest odłączony albo trwa kopia, daje kod 2 i nie ma zgody. Samo niczego nie usuwa.
- W folderze kompletu nie może być niczego obcego: podfolderu, archiwum ani pliku, którego nie ma w opisie kompletu.
- Gdy w komplecie brakuje pliku, `-DodajKomplet` i `-SprawdzKomplet` odmawiają, dopóki go nie przywrócisz.
- `-DodajKomplet` robi tę samą kontrolę na końcu. Przy odłączonym drugim miejscu zapisuje główne, kończy się kodem 1 i zgody nie daje.
- Nocny bieg nie ogląda archiwum, więc zgody nie daje nigdy: podaje tylko, kiedy komplet archiwizowano, i to polecenie.
- Zgoda dotyczy jednego, wymienionego folderu. Foldery obok mogą być jedynymi kopiami innej bazy o tej samej nazwie.
- W archiwum jest pełna i ostatnia różnicowa. Wcześniejsze punkty odtworzenia przepadają razem z kompletem: polecenie wypisuje ich daty.
- Zgoda dotyczy stanu z chwili kontroli i nie jest zapisywana. Powtórz polecenie bezpośrednio przed usunięciem.

Zanim usuniesz bazę z serwera: `-Dodaj`, potem `-Proba`, dopiero potem usunięcie.
Zadanie `archiwum INSERTGT` co sobotę sprawdza wpisy, którym minęło 28 dni od kontroli sum albo 365 dni od próby.

`ArchiwumDrugie` w sieci: zadanie działa jako SYSTEM i wchodzi tam jako konto komputera, nie jako użytkownik.
Tego wariantu nie testowano.

## Import starych plików mdf/ldf

`import-mdf.ps1` podłącza kopie plików, sprawdza je i zapisuje w archiwum. **Tylko na testowym SQL**, w wersji nie nowszej
niż serwer, na którym bazy mają być otwierane. Bazy żywe podaj w `-Pomin`.

```powershell
.\import-mdf.ps1 -Konfiguracja D:\test\import.psd1 -Zrodlo D:\test\stare-pliki -Raport D:\test\raport.csv -Pomin ZYWA1,ZYWA2
```

- Pliki źródłowe są tylko czytane. Bez kopii dziennika import odmawia, gdy SQL widzi plik pod jego oryginalną ścieżką.
- Kod 0: wszystkie bazy są w archiwum, w obu miejscach, jeśli są dwa. Kod 1: brakuje drugiego miejsca (w raporcie `BEZ DRUGIEGO`);
  podłącz dysk i uruchom `archiwum.ps1 -Uzupelnij`. Kod 2: co najmniej jednej bazy nie udało się zaimportować (`BLAD` w raporcie)
  albo spis archiwum ma braki. Dopóki kod nie jest 0, nie usuwaj plików źródłowych.

## Prawa

### Kopia na żądanie bez praw administratora

Użytkownik nie robi kopii sam, tylko uruchamia zadanie, a kopię robi SYSTEM. Nie potrzebuje praw w SQL ani w folderach
i nie widzi plików kopii. Administrator nadaje prawo raz, grupie albo kontu:

```powershell
powershell -ExecutionPolicy Bypass -File .\instaluj.ps1 -Konfiguracja INSERTGT -Uruchamiajacy 'FIRMA\Kopie SQL'
```

Użytkownik uruchamia:

```powershell
& 'C:\Program Files\mssql-kopie\uruchom-kopie.bat' INSERTGT
```

Skrypt czeka na koniec i zwraca kod biegu (tabela wyżej). Gdy kopia już trwa, czeka na jej wynik. Ponowna instalacja bez
`-Uruchamiajacy` niczego nie zmienia, `-Uruchamiajacy ''` (w otwartym PowerShellu) odbiera prawo.

### Czego brakuje

```powershell
powershell -ExecutionPolicy Bypass -File 'C:\Program Files\mssql-kopie\sprawdz-prawa.ps1' -Konfiguracja INSERTGT
```

Wypisuje braki w każdej bazie i w folderach, z poleceniem naprawy; sam praw nie zmienia. Uruchamia administrator Windows, który jest
też administratorem SQL. `-Dla Ja` sprawdza konto uruchamiające zamiast nocnego zadania. Kod: 0 prawa są, 2 czegoś brakuje,
3 czegoś nie dało się sprawdzić. Prawo usługi SQL do folderu sprawdza próbną kopią bazy `model`, zaraz kasowaną; w historii `msdb` zostaje wpis.

### Zadanie SYSTEM

Zadanie działa jako SYSTEM. `uprawnienia.sql` daje mu `db_backupoperator` w każdej bazie i w `model` oraz `CREATE ANY DATABASE`.
Nowe bazy dziedziczą prawo z `model`. Baza dołączona lub odtworzona z pliku go nie ma, jeśli nie było go w pliku: bieg kończy się
wtedy kodem 2 i podaje polecenie; wystarczy ponownie uruchomić `uprawnienia.sql`.

Zadanie z Harmonogramu może mieć w SQL więcej, niż wynika z `uprawnienia.sql`. Na Windows 10 z SQL 2019 proces SYSTEM dostaje grupę
`NT SERVICE\Winmgmt`, a ta po instalacji SQL jest sysadmin. Dlatego nocny bieg sam ogranicza swoją sesję do praw loginu SYSTEM.
Nie jest to zabezpieczenie przed kimś, kto ma już prawa administratora Windows.

Próbne odtworzenie z archiwum wymaga roli sysadmin. Gdy zadanie `archiwum` jej nie ma, zgłasza zaległą próbę z gotowym poleceniem.

## Czego zestaw nie robi

Kopii dziennika transakcji (baza w modelu FULL dostaje ostrzeżenie), kopii zdalnych instancji, poczty.
`RESTORE VERIFYONLY` nie dowodzi, że dane są dobre: raz na jakiś czas zrób próbę odtworzenia.

Niesprawdzone: udział sieciowy jako miejsce archiwum, wersje SQL inne niż 2019, grupy dostępności, FILESTREAM.

## Testy

`testy\postaw-instancje.ps1` stawia instancję `KOPIETEST`; `test-glowny.ps1`, `test-bledy.ps1`, `test-archiwum.ps1`, `test-prawa.ps1`, `test-dysk.ps1`, `test-audyt.ps1` działają tylko na niej
i **usuwają z niej wszystkie bazy użytkownika**; odmawiają, gdy są tam bazy spoza testów. `test-system.ps1` (administrator) sprawdza zadanie na koncie SYSTEM i kasuje bazy na tych samych zasadach.
`test-uprawnienia.ps1`, `test-znacznik.ps1`, `test-rev002.ps1` i `test-gotowce.ps1` (przywracanie jednym kliknięciem) zakładają i usuwają tylko własne bazy.
