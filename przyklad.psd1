@{
  Instancja      = '.\INSERTGT'
  FolderKopii    = 'D:\kopie-sql'
  FolderProby    = 'D:\proba-sql'
  Archiwum       = 'D:\archiwum-sql'     # własny folder, nie cały dysk; dysk może być odłączany; '' = bez archiwum
  ArchiwumDrugie = ''                    # drugie miejsce, poza serwerem; '' = tylko jedno
  Tryb           = 'pelne-i-roznicowe'   # albo 'tylko-pelne' (okres przejściowy)
  PelnaDzien     = 'Sunday'
  PelnaMaxDni    = 7                     # starsza pełna = nowa pełna, nawet w inny dzień
  Komplety       = 2                     # ile sprawdzonych kompletów zostaje
  HistoriaDni    = 7                     # ile dni wstecz musi zostać, także gdy pełna powstaje co noc; 0 = liczą się tylko Komplety
  KontrolaPelnejDni = 1                  # co ile dni ponownie sprawdzać pełną, od której zależą różnicowe; 0 = nigdy
  Roznicowe      = 0                     # ile różnicowych w komplecie; 0 = wszystkie, 1 = jak w 3.5
  Pomin          = @()                   # wyjątki, zawsze widoczne w dzienniku
  BazySystemowe  = $true                 # master i msdb, zawsze pełne
}
