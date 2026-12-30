# Archiwum na wspólnym dysku, który bywa odłączony. Dysk udaje litera Q: z subst.
. (Join-Path $PSScriptRoot 'pomoc.ps1')
if (Test-Path 'Q:\') { throw 'Litera Q: jest zajęta' }
$tag = "dysk_$(Get-Date -Format HHmmss)"; $f = "$T\kopie\$tag"; $dysk = "$T\archiwum\$tag"; $inny = "$T\archiwum2\$tag"
foreach ($d in $dysk, $inny) { [void][IO.Directory]::CreateDirectory("$d\MK") ; [IO.File]::WriteAllText("$d\MK\cudzy.txt", 'cudzy') }
$konf = Nowa-Konfiguracja $tag @{ Archiwum = 'Q:\sql' }
function Arch { $ErrorActionPreference = 'Continue'; $script:Wyjscie = & powershell.exe -NoProfile -NonInteractive -ExecutionPolicy Bypass -File "$Repo\archiwum.ps1" -Konfiguracja $konf @args 2>&1 | Out-String; $LASTEXITCODE }
function Odcisk-Cudzych([string]$d) { (Get-ChildItem $d -Force | Where-Object Name -ne 'sql' | ForEach-Object Name) -join ',' }
Usun-Bazy; Nowa-Baza 'a'
try {
  "-- dysk odłączony"
  Sprawdz 'zwykła kopia: kod 0' ((Bieg $konf) -eq 0) $script:Wyjscie
  Sprawdz '-Zaloz: kod 2' ((Arch -Zaloz) -eq 2 -and $script:Wyjscie -match 'Nie ma dysku') $script:Wyjscie
  Sprawdz '-Dodaj: kod 2, bez zapisu gdzie indziej' ((Arch -Dodaj 'a') -eq 2 -and $script:Wyjscie -match 'niedostępne') $script:Wyjscie
  Sprawdz '-Okresowo: tylko ostrzeżenie, kod 1' ((Arch -Okresowo) -eq 1 -and $script:Wyjscie -match 'kontrola odłożona') $script:Wyjscie

  "-- dysk podłączony"
  & subst.exe Q: $dysk
  Sprawdz 'bez -Zaloz nic nie zapisuje' ((Arch -Dodaj 'a') -eq 2 -and -not (Test-Path 'Q:\sql')) $script:Wyjscie
  [void](Arch -Zaloz)
  Sprawdz '-Zaloz działa' (Test-Path 'Q:\sql\mssql-kopie-archiwum.json') $script:Wyjscie
  Sprawdz '-Dodaj działa' ((Arch -Dodaj 'a') -le 1 -and (Test-Path 'Q:\sql\a\*\kopia.zip')) $script:Wyjscie
  Sprawdz 'na dysku przybył tylko nasz folder, cudzy plik bez zmian' ((Odcisk-Cudzych $dysk) -eq 'MK' -and [IO.File]::ReadAllText("$dysk\MK\cudzy.txt") -eq 'cudzy')

  "-- pod tą samą literą inny dysk"
  & subst.exe Q: /D; & subst.exe Q: $inny
  Sprawdz 'inny dysk: odmowa i brak zapisu' ((Arch -Dodaj 'a') -eq 2 -and -not (Test-Path 'Q:\sql')) $script:Wyjscie
  Sprawdz 'zwykła kopia dalej działa' ((Bieg $konf) -le 1) $script:Wyjscie

  "-- cudzy folder i cały dysk w konfiguracji"
  $konf = Nowa-Konfiguracja "${tag}_b" @{ Archiwum = 'Q:\MK' }
  Sprawdz '-Zaloz w cudzym, niepustym folderze: odmowa' ((Arch -Zaloz) -eq 2 -and @(Get-ChildItem 'Q:\MK').Count -eq 1) $script:Wyjscie
  $konf = Nowa-Konfiguracja "${tag}_c" @{ Archiwum = 'Q:\' }
  Sprawdz 'cały dysk jako archiwum: odmowa' ((Arch -Zaloz) -eq 2 -and $script:Wyjscie -match 'nie cały dysk') $script:Wyjscie

  "-- drugie miejsce odłączone"
  $a = "$T\archiwum\${tag}_1"
  $konf = Nowa-Konfiguracja "${tag}_d" @{ Archiwum = $a; ArchiwumDrugie = 'Q:\sql' }
  Sprawdz 'oba miejsca założone' ((Arch -Zaloz) -eq 0) $script:Wyjscie
  Sprawdz 'dodanie do obu' ((Arch -Dodaj 'a') -eq 0) $script:Wyjscie
  $j = @(Get-ChildItem $a -Recurse -Filter kopia.json)[0].FullName; $przed = (Read-Json $j).Sprawdzono
  & subst.exe Q: /D
  Sprawdz '-Sprawdz: kod 1, data kontroli bez zmian' ((Arch -Sprawdz) -eq 1 -and (Read-Json $j).Sprawdzono -eq $przed) $script:Wyjscie
  Sprawdz '-Dodaj: odmowa, bo nie da się zapisać obu' ((Arch -Dodaj 'a') -eq 2 -and @(Get-ChildItem $a -Recurse -Filter kopia.json).Count -eq 1) $script:Wyjscie
} finally { if (Test-Path 'Q:\') { & subst.exe Q: /D } }
Usun-Bazy
Koniec
