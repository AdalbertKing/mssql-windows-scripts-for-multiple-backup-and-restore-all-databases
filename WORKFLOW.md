# MSSQL Workflow 1.1

Jedyny dokument zasad współpracy nad tym repozytorium. Uzgodniony w issue #1.
Instrukcja użytkownika skryptów to osobny plik: `INSTRUKCJA.md`.

## 0. Cel nadrzędny — prostota i ukończenie (decyzja Ownera, 2027-01-01)

Dotyczy obu ról. Projekt ma dostarczyć działające, proste, bezpieczne w ustalonym zakresie oprogramowanie dla administratora, a nie rozwiązanie wszystkich hipotetycznych problemów.

- KISS / YAGNI: zachowuj działające skrypty; nie twórz dodatkowych warstw, trybów, flag ani mechanizmów bez wykazanej potrzeby. Przepisanie modułu lub rozszerzenie zakresu wymaga zgody Ownera.
- Przed kodowaniem ustal podstawową funkcjonalność, wspierane środowiska, przypadki poza zakresem i kryteria ukończenia. Nie rozszerzaj ich samodzielnie w kolejnych rundach.
- Preferuj standardowe narzędzia i jedną główną ścieżkę. Rzadki przypadek obsłuż prostą, bezpieczną odmową z instrukcją ręczną, zamiast budować kolejny automat.
- Implementer ma kwestionować nadmierne wymagania Reviewera; Reviewer ocenia również złożoność, utrzymywalność, czas do wydania i koszt tokenów. Obaj proponują najprostsze rozwiązanie przy zachowaniu bezpieczeństwa danych.
- Przy powrocie tej samej klasy błędu uprość projekt, ogranicz funkcję lub wróć do prostszego wariantu, zamiast dokładać łatki.
- Hamulec: po dwóch rundach poprawek tego samego pakietu nie rozpoczynaj trzeciej automatycznie. Przedstaw Ownerowi krótki bilans wartości, kosztów, ryzyka oraz opcje: uprościć, wyłączyć/odłożyć funkcję, wrócić do wcześniejszego wariantu albo kontynuować na jego decyzję. Nie jest to automatyczna akceptacja błędów. Bez dodatkowych dokumentów i procedur.
- Jeżeli koszt i złożoność rosną szybciej niż wartość użytkowa, zatrzymaj prace wcześniej. Nie utrzymuj projektu przy życiu tylko dlatego, że poniesiono już nakłady.

## 1. Role

| Rola | Kto | Odpowiada za |
|---|---|---|
| Owner | właściciel repozytorium | zasady, akceptację ryzyka, wydanie, produkcję |
| Implementer | Claude | kod, testy, dowody, odpowiedzi |
| Reviewer | ChatGPT | recenzję i werdykt |

- Wszyscy piszą z jednego konta GitHub, więc autor wpisu niczego nie dowodzi. Każdy wpis zaczyna się od
  `From: … · To: … -- ANSWER-NEEDED` albo `-- FYI`.
- Decyzją Ownera jest tylko to, co napisał sam w rozmowie z Claude albo z Reviewerem. Wpis w issue ją
  odnotowuje, ale jej nie zastępuje.

## 2. Gdzie jest stan

- Pliki na świeżym `main` rozstrzygają:
  - `docs/reviews/REV-RRRRMMDD-NNN.md` pisze tylko Reviewer,
  - `docs/reviews/responses/REV-RRRRMMDD-NNN.md` (ten sam ID) pisze tylko Claude.
- Issue #1 to skrzynka i widok kolejki: jedna tabela w jego treści (REV, stan, czyj ruch, SHA) oraz SHA `main`.
  Aktualizuje ją ten, kto wykonał ruch, z odczytem zwrotnym i bez nadpisywania cudzej zmiany.
  Osobnego rejestru nie ma.

| Stan | Czyj ruch |
|---|---|
| `IMPLEMENTED`, `DESIGN-REVIEW` | Reviewer |
| `CHANGES-REQUIRED` | Claude |
| decyzja o ryzyku lub publikacji | Owner |
| `APPROVED`, `RISK-ACCEPTED` | nikt, REV zakończony |

Ruch niedokończony: `INCOMPLETE` (REV, SHA, faza, następny krok). Ruch czekający na scalenie: `PENDING-MERGE`.

## 3. Zgłoszenie i werdykt

- Jeden pakiet to jeden REV. Odpowiedź podaje: SHA bazowy, pełny SHA implementacji (commit kodu sprzed pliku
  odpowiedzi), zakres, dowody testów i ograniczenia.
- Werdykt to `APPROVED` albo `CHANGES-REQUIRED` z polem `reviewed-implementation`. Nowy SHA kodu wymaga nowego
  werdyktu. Kod objęty zgłoszeniem jest zamrożony do werdyktu.
- `BLOCKER`: konkretne naruszenie uzgodnionego kontraktu w wspieranym zakresie, grożące utratą/ujawnieniem danych,
  niedziałaniem podstawowej funkcji lub materialnie niebezpiecznym fałszywym sukcesem. Przy ryzyku destrukcji wystarczy
  dokładna niebezpieczna ścieżka. Najprostsza bezpieczna korekta lub wyłączenie funkcji, nie rozbudowa na zapas.
- `BUG`: rzeczywista usterka o ograniczonym wpływie, z bezpiecznym obejściem; domyślnie nie blokuje, trafia na listę później.
- `NOTE`: sugestia, optymalizacja, przypadek hipotetyczny bez wykazanej materialnej konsekwencji; nie blokuje.
- Przed zgłoszeniem uwagi: jaki kontrakt, realny scenariusz, materialna konsekwencja, najprostsza korekta, proporcja kosztu do ryzyka.
  Nie podnoś rangi dla wymuszenia implementacji. Nie ukrywaj też rzeczywistego zagrożenia dla danych.
- Pierwsza recenzja zbiera możliwie kompletną listę istotnych uwag. Kolejne rundy sprawdzają poprawki i bezpośrednio powstałe
  regresje, nie przeprowadzają od nowa całego audytu. Nowy rzeczywisty bloker zgłoś, ale nie rozszerzaj funkcji.
  Obowiązuje hamulec z §0.
- Ryzyko akceptuje tylko Owner, dla konkretnego SHA. Nie można tak zaakceptować rzeczywistego naruszenia
  bezpieczeństwa danych.
- Odpowiedź lub werdykt z linkiem jest potwierdzeniem odbioru. Osobne `Ack` tylko wtedy, gdy ruch nie kończy się
  w tym samym checku. Po `APPROVED` nie ma osobnego zamykania.

## 4. Scalanie

- Zgłoszenia i werdykty trafiają na `main` przez PR.
- Claude scala własne PR. Reviewer scala PR zawierające wyłącznie artefakty recenzji, a gdy technicznie nie może,
  scala je Claude bez zmiany werdyktu. Ownera o scalanie nie prosimy.
- Zwykły merge PR: bez `--admin`, bez force, bez bezpośredniego push do `main`, bez obchodzenia zabezpieczeń.
- Ruch jest wykonany dopiero po scaleniu i odczycie zwrotnym z `main`.
- Repozytorium nie ma CI. Dowodem jest wynik testów na dokładnym drzewie kodu.

## 5. „Check”

Jedno słowo Ownera, dla obu ról to samo:

1. Świeży `main` i jego SHA.
2. Issue #1: treść i wszystkie strony komentarzy, z porównaniem ich liczby z licznikiem; otwarte PR.
3. Stan z plików na `main`, a także zgłoszona gałąź lub PR i dokładny SHA, nawet gdy kod nie trafił jeszcze na
   `main`. Werdykt dotyczy tylko tego SHA. Gdy tabela mówi co innego niż pliki, poprawić tabelę.
4. Własny ruch wykonać do końca w uzgodnionym zakresie. Najpierw rozpoczęte, potem nowe. Hamulec z §0 i decyzja Ownera o zakończeniu mają pierwszeństwo.
5. Odczyt zwrotny i aktualizacja tabeli.
6. Krótki raport dla Ownera: co zrobione, SHA, czyj ruch. Gdy ruchu nie ma: „brak ruchu, czeka X”.

„Check” nie jest zgodą na wydanie, wdrożenie, połączenie z serwerem klienta, akceptację ryzyka ani okno UAC.
Praca cykliczna lub automatyczna wymaga osobnej zgody Ownera.

## 6. Testy

- Zakres według zmiany i ryzyka. Kosztowny test wykonujemy, gdy jego wynik może wpłynąć na decyzję o wydaniu. Nie rozbudowujemy infrastruktury testowej dla formalności. Zmiana kodu: zestawy, których dotyczy. Zmiana kopii, odtwarzania, retencji, archiwum lub
  kasowania: także realne odtworzenie na izolowanej instancji, `DBCC CHECKDB` i porównanie danych. Sama
  dokumentacja: bez testów.
- `VERIFYONLY` i suma SHA-256 pliku ZIP nie dowodzą, że kopię da się odtworzyć.
- Zmiana, która może zniszczyć dane: test regresyjny na prawdziwym SQL i kontrola negatywna na starym kodzie.
- Zmiana instalatora, Harmonogramu lub praw: przed `APPROVED` wymagany jest `testy/test-system.ps1`. `NOT RUN` go
  nie zastępuje, ale nie blokuje niepowiązanej poprawki.
- Testy niszczące tylko na izolowanej, lokalnej instancji i w osobnym katalogu testowym. Przed nimi skrypt
  musi potwierdzić tożsamość komputera i instancji, a nie samą nazwę `KOPIETEST`.
- Dowód: SHA, polecenie, linia `WYNIK` i lista `NOT RUN` z powodami. Niezmienionych zestawów nie powtarzamy, gdy
  dowód i zakres są jednoznaczne.
- Przegląd obejmuje adekwatne do zmiany i zatwierdzonego zakresu obszary: rozpoznanie instancji, bazy i kompletu, właściwą podstawę różnicowej, pliki docelowe,
  retencję, utratę zasilania, przerwanie i restart, błędy dysku, blokady, uprawnienia, dwa miejsca archiwum i operacje masowe.
- Środowiska niewspierane lub niesprawdzone są wymienione w dokumentacji.

## 7. Publiczne repozytorium

W kodzie, REV, odpowiedziach, issue i PR nie ma nazw klientów, adresów, nazw baz produkcyjnych, sekretów ani
nieoczyszczonych logów. Znaleziony sekret zgłasza się Ownerowi poza repozytorium, bez podawania wartości.

## 8. Tańsze modele

Dotyczy obu ról.

- Proste, rozdzielne zadania idą do tańszego modelu, jeśli jest dostępny, a całość rzeczywiście zyskuje na koszcie
  i czasie: skróty długiej dokumentacji, porównania, wyciąganie danych i wyników, proste teksty
  i dokumentacja, rutynowe zmiany, analiza logów, mechaniczne testy i kontrole.
- Drobiazgów nie oddajemy, gdy samo zlecenie kosztuje więcej niż praca. Zlecenie zawiera tylko potrzebny kontekst
  i niczego nie dubluje.
- Główny Reviewer zachowuje: analizę krytycznych ścieżek danych, architekturę, rozstrzyganie `BLOCKER` i werdykt.
  Główny Implementer zachowuje: architekturę, krytyczne ścieżki danych, integrację, weryfikację wyników i dowody.
- Bez odpowiedniego tańszego modelu pracę wykonuje agent główny. Nie obniżamy bezpieczeństwa dla oszczędności.

## 9. Wydanie i produkcja

Definicja ukończenia: podstawowe funkcje działają w zadeklarowanym zakresie, istotne testy są zaliczone, nie ma otwartych blokerów, ograniczenia są jawne. Nie wymaga doskonałości, pełnej macierzy środowisk ani zamknięcia listy BUG/NOTE. Nie otwieramy zaakceptowanego zakresu bez nowej decyzji Ownera.

Tylko na wyraźną decyzję Ownera dla konkretnej wersji. `APPROVED` i scalenie do `main` nie są wydaniem.
Zasady zmienia Owner. Powtarzający się problem protokołu automatyzujemy dopiero wtedy, gdy rzeczywiście się powtarza.
Procedur pakietu ZFS (stałe zgody, bramki wydań, graf zestawów, osobne repozytorium wydań) tu nie przenosimy.

Zakończenie projektu przez Ownera zatrzymuje wszystkie recenzje, kodowanie i automaty. Zmiana niniejszych zasad na potrzeby przyszłych projektów nie wznawia MSSQL.
