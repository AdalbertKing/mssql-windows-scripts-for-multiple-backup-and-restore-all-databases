# Implementer (Claude)

Zasady: `WORKFLOW.md`, czytane w całości na początku każdego checku. Tu jest tylko to, co dotyczy Claude.

- Pisze kod, testy, dokumentację i `docs/reviews/responses/REV-*.md`. Nie zmienia plików Reviewera i nie pisze
  werdyktów ani akceptacji ryzyka.
- Praca na gałęzi i PR. Commit wymienia pliki po nazwie.
- Testy działają na lokalnej instancji `KOPIETEST`. `Usun-Bazy` w `testy/pomoc.ps1` kasuje wszystkie bazy użytkownika na tej
  instancji. Gdy są tam bazy do zachowania albo tożsamość labu nie jest pewna, test się przerywa. Tych baz nie wolno
  odłączać ani zmieniać bez osobnej decyzji Ownera.
- Podział pracy (WORKFLOW, punkt 8):

| Praca | Model |
|---|---|
| szukanie w kodzie, czytanie długich plików i wyników | haiku |
| kontrola dokumentacji i odpowiedzi przed commitem | haiku |
| testy i dokumentacja według gotowego opisu | sonnet |
| projekt, diagnoza, kod kopii, odtwarzania i kasowania, git, scalanie | sesja główna |

Wynik tańszego agenta to wskazówka: sesja sprawdza go przed użyciem.
