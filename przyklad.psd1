@{
  Instancja      = '.\INSERTGT'
  FolderKopii    = 'D:\kopie-sql'
  FolderProby    = 'D:\proba-sql'
  Archiwum       = 'D:\archiwum-sql'     # retencja tu nie zagląda; '' = bez archiwum
  ArchiwumDrugie = ''                    # drugie miejsce, poza serwerem
  Tryb           = 'pelne-i-roznicowe'   # albo 'tylko-pelne' (okres przejściowy)
  PelnaDzien     = 'Sunday'
  PelnaMaxDni    = 7                     # starsza pełna = nowa pełna, nawet w inny dzień
  Komplety       = 2                     # ile sprawdzonych kompletów zostaje
  Roznicowe      = 0                     # ile różnicowych w komplecie; 0 = wszystkie, 1 = jak w 3.5
  Pomin          = @()                   # wyjątki, zawsze widoczne w dzienniku
  BazySystemowe  = $true                 # master i msdb, zawsze pełne
}
