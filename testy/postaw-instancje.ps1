#requires -Version 5.1
#requires -RunAsAdministrator
# Stawia testowa instancje SQL Server Express i maly wolumin do proby braku miejsca.
# Uruchamia czlowiek: skrypt pyta o zgode na warunki licencji Microsoftu.
param(
  [Parameter(Mandatory)][string]$Instalator,
  [string]$Folder = 'D:\sqltest',
  [string]$Instancja = 'KOPIETEST',
  [Parameter(Mandatory)][string]$Administrator   # konto Windows, ktore bedzie sysadmin instancji testowej
)
$ErrorActionPreference = 'Stop'
$wynik = Join-Path $Folder 'instalacja.txt'
try {
  if (Get-Service "MSSQL`$$Instancja" -ea 0) { throw "Instancja $Instancja juz istnieje." }
  $p = Get-AuthenticodeSignature -LiteralPath $Instalator
  if ($p.Status -ne 'Valid' -or $p.SignerCertificate.Subject -notmatch 'O=Microsoft Corporation') { throw 'Instalator nie ma waznego podpisu Microsoftu.' }
  New-Item -ItemType Directory -Force $Folder | Out-Null
  # Pliki baz nie powinny lezec w folderze skompresowanym przez NTFS
  & compact.exe /U $Folder | Out-Null
  foreach ($d in 'program','wspolne','dane','kopie','proba','archiwum','archiwum2','maly') { New-Item -ItemType Directory -Force (Join-Path $Folder $d) | Out-Null }

  Write-Host "Rozpakowuje instalator do $Folder\media ..."
  $x = Start-Process $Instalator -ArgumentList '/Q',"/X:$Folder\media" -Wait -PassThru
  if ($x.ExitCode) { throw "Rozpakowanie: kod $($x.ExitCode)" }
  Write-Host ''
  Write-Host 'Warunki licencji SQL Server 2019 Express (pliki):'
  Get-ChildItem "$Folder\media" -Recurse -Include '*license*' -File | ForEach-Object { Write-Host "  $($_.FullName)" }
  Write-Host ''
  if ((Read-Host 'Czy akceptujesz warunki licencji? Wpisz TAK') -cne 'TAK') { throw 'Brak zgody na licencje.' }

  Write-Host 'Instalacja trwa kilka minut ...'
  $a = '/Q','/ACTION=Install','/FEATURES=SQLENGINE',"/INSTANCENAME=$Instancja",'/IACCEPTSQLSERVERLICENSETERMS',
       "/INSTANCEDIR=$Folder\program","/INSTALLSHAREDDIR=$Folder\wspolne","/SQLUSERDBDIR=$Folder\dane","/SQLUSERDBLOGDIR=$Folder\dane",
       "/SQLSYSADMINACCOUNTS=`"$Administrator`"",'/TCPENABLED=0','/NPENABLED=0','/SQLSVCSTARTUPTYPE=Manual','/BROWSERSVCSTARTUPTYPE=Disabled','/UPDATEENABLED=0'
  $i = Start-Process "$Folder\media\setup.exe" -ArgumentList $a -Wait -PassThru
  if ($i.ExitCode -notin 0,3010) { throw "Instalacja SQL: kod $($i.ExitCode); dziennik w folderze Setup Bootstrap\Log" }
  if ((Get-Service "MSSQL`$$Instancja").Status -ne 'Running') { Start-Service "MSSQL`$$Instancja" }

  # Maly wolumin (odlacza sie po restarcie Windows, plik zostaje)
  $dp = "create vdisk file=`"$Folder\maly.vhd`" maximum=64 type=fixed","select vdisk file=`"$Folder\maly.vhd`"",'attach vdisk',
        'create partition primary','format fs=ntfs quick label=sqlmaly',"assign mount=`"$Folder\maly`""
  [IO.File]::WriteAllLines("$Folder\maly-diskpart.txt", $dp)
  & diskpart.exe /s "$Folder\maly-diskpart.txt"
  if ($LASTEXITCODE) { throw "diskpart: $LASTEXITCODE" }

  foreach ($d in 'kopie','proba','archiwum','archiwum2','maly') {
    & icacls.exe "$Folder\$d" /grant "NT SERVICE\MSSQL`$${Instancja}:(OI)(CI)M" "${Administrator}:(OI)(CI)M" | Out-Null
  }
  'OK' | Set-Content $wynik
  Write-Host 'GOTOWE.'
} catch {
  if (Test-Path $Folder) { "BLAD: $_" | Set-Content $wynik }
  Write-Host "BLAD: $_" -ForegroundColor Red
}
Read-Host 'Enter zamyka okno'
