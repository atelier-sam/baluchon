# ============================================================
#  Baluchon - installeur Windows
#  Usage :  irm https://raw.githubusercontent.com/atelier-sam/baluchon/main/install.ps1 | iex
#  Installe Baluchon dans %USERPROFILE%\.baluchon et les commandes courtes "baluchon" / "baluchon1"
#  (alias historiques : "ccp" / "ccp1").
#
#  UNE seule chaine d'installation pour les deux systemes. Ce script ne fait que ce que Windows exige
#  en plus :
#   1. Git portable (bash + outils) dans .baluchon\git-win, verifie contre une empreinte
#      epinglee dans cet installeur signe ; le menu de Baluchon est le meme script bash que sur Mac, lance par ce bash.
#   2. SHA256SUMS de la derniere release, SIGNE (ssh-keygen -Y verify, cle ci-dessous), puis
#      install.sh de cette release, verifie contre SHA256SUMS.
#   3. install.sh, lance par le bash de Git portable : il pose et verifie TOUT le reste exactement
#      comme sur Mac (wizard, bibliotheque, desinstalleur, noyau, claude.exe contre le manifest
#      d'Anthropic, gum contre son empreinte epinglee, releve signe qui rend la relance immediate et
#      autorise "Partir"), puis appelle le crochet de la couche s'il y en a une.
#   4. Les commandes .cmd et le PATH de l'utilisateur.
#  Toute verification qui echoue ARRETE l'installation.
#
#  Variables (facultatives) : BALUCHON_DIR, CCP_DL (source de la release ; la signature reste exigee),
#  BALUCHON_OUVRIR_MENU=1 (ouvre le menu a la fin), BALUCHON_ETAT_SORTIE et BALUCHON_ETAPES (voir install.sh),
#  BALUCHON_CACHE (dossier de fichiers deja telecharges par l'appelant, nommes <sha256>.bin : Git portable et
#  Claude ; une copie n'est prise que si son empreinte RECALCULEE est celle attendue, sinon telechargement normal).
#  BALUCHON_GIT_CACHE_SHA256 : l'assistant exige cette epingle exacte et interdit le repli reseau de Git et Claude.
#  Fichier volontairement en ASCII (pas d'accents) : PowerShell 5.1 lit les scripts sans BOM en ANSI.
# ============================================================
$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$ProgressPreference = "SilentlyContinue"   # Invoke-WebRequest est 10x plus lent avec la barre

$CcpDl  = if ($env:CCP_DL) { $env:CCP_DL } else { "https://github.com/atelier-sam/baluchon/releases/latest/download" }
$Signer = "baluchon-release ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIRcs8TrzgdQa1DTZ/Tdt2qUYCBeNuJ1p/DP27yyDttp"
# Source unique pour le prechargement Rust et la porte d'inventaire. Changer les deux lignes ensemble.
$PortableGitUrl = 'https://github.com/git-for-windows/git/releases/download/v2.56.1.windows.2/PortableGit-2.56.1.2-64-bit.7z.exe'
$PortableGitSha256 = '61c3b2828a05e801c8b0f70abfd6df3d8af8c25dfd117d96aadb28f6f326f391'
$SignerId = ($Signer -split ' ')[0]
$Dir    = [IO.Path]::GetFullPath($(if ($env:BALUCHON_DIR) { $env:BALUCHON_DIR } else { "$env:USERPROFILE\.baluchon" })).TrimEnd([char[]]@("\", "/"))
$W      = Join-Path $env:TEMP ("baluchon-install-" + [guid]::NewGuid().ToString("N"))

# Sortie avec code. Lance par -File (amorce de la couche, essais) : `exit`, dont l'appelant lit le code. Lance par
# `irm ... | iex` (README) : `exit` FERMERAIT la fenetre PowerShell de l'utilisateur avant qu'il ait lu le message
# (mesure le 16/11/2026) ; on pose alors $LASTEXITCODE et `break`, qui arrete le script sans tuer PowerShell (meme
# geste que l'installeur de Scoop). Jamais appele depuis une boucle : `break` en sortirait seulement.
function Stop-Install([int]$code) {
  if ($PSCommandPath) { exit $code }
  $global:LASTEXITCODE = $code
  break
}
# Reperes d'etape (BALUCHON_ETAPES=1) : meme contrat que etape() d'install.sh, ecrits sur la sortie standard
# brute (pas Write-Host) pour qu'un appelant qui la lit ligne a ligne les recoive dans l'ordre.
function Etape($code, $statut) { if ($env:BALUCHON_ETAPES -eq "1") { [Console]::Out.WriteLine("@@etape $code $statut"); [Console]::Out.Flush() } }
function Fail($msg) { Etape "fin" "echec"; Write-Host "X $msg" -ForegroundColor Red; Stop-Install 1 }
function Ok($msg)   { Write-Host "OK $msg" -ForegroundColor Green }
function Say($msg)  { Write-Host ". $msg" -ForegroundColor Cyan }
function Sha($path) { (Get-FileHash -Algorithm SHA256 -LiteralPath $path).Hash.ToLower() }
function Get($url, $out) { Invoke-WebRequest -Uri $url -OutFile $out -UseBasicParsing }
function Write-BaluchonCommand($path, $ligne) {
  # Cmd lit d'abord la ligne ASCII qui change de page de codes, puis le chemin UTF-8.
  # Sans cela PowerShell 5.1 et cmd n'emploient pas forcement la meme page pour les accents.
  [IO.File]::WriteAllText($path, "@chcp 65001 >nul 2>&1`r`n$ligne`r`n", [Text.UTF8Encoding]::new($false))
}

# "Partir" (menu) efface tout SAUF git-win, dont le bash tourne encore, et pose .baluchon-a-finir (voir
# uninstall.sh). Cette fonction finit le travail une fois bash termine : git-win avec reessais (un guetteur
# bash peut survivre ~2 s au menu), le temoin, puis le dossier SEULEMENT s'il est vide (Directory.Delete non
# recursif) : rien d'autre n'est jamais efface ici. Rend $true si plus rien ne reste du dossier.
function Finish-Depart {
  if (-not (Test-Path -LiteralPath "$Dir\.baluchon-a-finir") -or (Test-Path -LiteralPath "$Dir\.baluchon-install")) { return $false }
  # Local a la fonction : sous "Stop", PowerShell 5.1 fait d'une ligne d'erreur d'un programme natif (rmdir sur
  # un fichier encore ouvert) une erreur fatale ; ici un echec se constate en relisant le disque.
  $ErrorActionPreference = "Continue"
  Set-Location $env:TEMP
  # rmdir /s de cmd, pas Remove-Item -Recurse : celui de PowerShell 5.1 peut suivre une jonction et vider sa
  # cible ; rmdir retire la jonction elle-meme sans y entrer (on ne suit jamais un lien pour effacer).
  for ($i = 0; $i -lt 30 -and (Test-Path -LiteralPath "$Dir\git-win"); $i++) {
    & cmd.exe /d /c rmdir /s /q "$Dir\git-win" 2>$null
    if (Test-Path -LiteralPath "$Dir\git-win") { Start-Sleep -Seconds 1 }
  }
  if (-not (Test-Path -LiteralPath "$Dir\git-win")) { Remove-Item -LiteralPath "$Dir\.baluchon-a-finir" -Force -ErrorAction SilentlyContinue }
  try { [IO.Directory]::Delete($Dir, $false) } catch {}
  return -not (Test-Path -LiteralPath $Dir)
}

# Le verrou couvre aussi le parcours PowerShell et la pose des commandes, meme si les deux
# appels utilisent des orthographes differentes du chemin. Aucun fichier de verrou a effacer.
function Prendre-Verrou($nom) {
  $verrou = [Threading.Mutex]::new($false, $nom)
  try {
    try { if ($verrou.WaitOne(0)) { return $verrou } }
    catch [Threading.AbandonedMutexException] { return $verrou }
  } catch {
    $verrou.Dispose()
    throw
  }
  $verrou.Dispose()
}

# --- 1) Git portable (bash du menu, ssh-keygen, curl) ----------------------------------------
function Tester-OutilGit($chemin, $arguments, $sortie) {
  if (-not (Test-Path -LiteralPath $chemin -PathType Leaf)) { return $false }
  $psi = [Diagnostics.ProcessStartInfo]::new($chemin, $arguments)
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $psi.RedirectStandardInput = $true
  $proc = $null
  try {
    $proc = [Diagnostics.Process]::Start($psi)
    $proc.StandardInput.Close()
    $lu = $proc.StandardOutput.ReadToEndAsync()
    $null = $proc.StandardError.ReadToEndAsync()
    if ($proc.WaitForExit(60000)) {
      if ($proc.ExitCode -ne 0) { return $false }
      if ($lu.Wait(1000)) { return $lu.Result -match $sortie }
    } else {
      try { $proc.Kill() } catch {}
    }
  } catch { return $false }
  finally { if ($proc) { $proc.Dispose() } }
  # Un antivirus ou un disque lent peut retarder un Git sain. Seul un echec autorise son remplacement.
  throw "La sonde Git ne repond pas apres 60 s ($chemin)."
}

function Test-GitPortable($racine) {
  $arbre = Get-Item -LiteralPath $racine -Force -ErrorAction SilentlyContinue
  if (-not $arbre -or -not $arbre.PSIsContainer -or ($arbre.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $false }
  $temoin = Join-Path $W 'git-temoin.pub'
  [IO.File]::WriteAllText($temoin, ($Signer -split ' ', 2)[1] + "`n")
  return (Tester-OutilGit (Join-Path $racine 'bin/bash.exe') '--version' 'GNU bash, version') -and
         (Tester-OutilGit (Join-Path $racine 'usr/bin/ssh-keygen.exe') "-l -f `"$temoin`"" '\(ED25519\)')
}

function Deplacer-ArbreGit($source, $destination) {
  $item = Get-Item -LiteralPath $source -Force
  if ($item.PSIsContainer) { [IO.Directory]::Move($source, $destination) }
  else { [IO.File]::Move($source, $destination) }
}

function Supprimer-DossierGit($chemin) {
  # Comme Finish-Depart, cmd retire les jonctions sans parcourir leur cible. L'expansion tardive
  # garde litteraux les caracteres du chemin, meme si le nom du profil contient un % ou un !.
  $cmd = Join-Path ([Environment]::SystemDirectory) 'cmd.exe'
  $psi = [Diagnostics.ProcessStartInfo]::new($cmd, '/d /v:on /c rmdir /s /q "!BALUCHON_GIT_A_EFFACER!" 2>nul')
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.EnvironmentVariables['BALUCHON_GIT_A_EFFACER'] = $chemin
  $p = [Diagnostics.Process]::Start($psi)
  try { $p.WaitForExit() } finally { $p.Dispose() }
}

function Effacer-ArbreGit($chemin) {
  $item = Get-Item -LiteralPath $chemin -Force -ErrorAction SilentlyContinue
  if (-not $item) { return }
  try {
    if ($item.PSIsContainer) { Supprimer-DossierGit $chemin }
    else { [IO.File]::Delete($chemin) }
  } catch {}
  if (Get-Item -LiteralPath $chemin -Force -ErrorAction SilentlyContinue) {
    Say "Dossier Git encore utilise, effacement a la prochaine relance : $chemin"
  }
}

function Retablir-GitPortable($destination, $precedent, $stage) {
  $pose = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
  if ($pose) { Deplacer-ArbreGit $destination $stage }
  try { Deplacer-ArbreGit $precedent $destination }
  catch {
    if ($pose) { Deplacer-ArbreGit $stage $destination }
    throw
  }
}

# L'archive auto-extractible affiche "Please, wait" avec un bouton Cancel, meme avec son option -gm2 (essaye sous
# Windows 11). Lancee cachee, elle n'affiche rien. Une question eventuelle serait cachee aussi : d'ou la duree limitee.
function Extraire-SansFenetre($archive, $vers) {
  $demarrage = New-Object Diagnostics.ProcessStartInfo $archive, "-o`"$vers`" -y"
  $demarrage.UseShellExecute = $true
  $demarrage.WindowStyle = 'Hidden'
  $extraction = [Diagnostics.Process]::Start($demarrage)
  $duree = [Diagnostics.Stopwatch]::StartNew()
  try {
    while (-not $extraction.WaitForExit(500)) {
      if ($duree.Elapsed.TotalMinutes -ge 20) { throw "Extraction de Git portable trop longue, arretee." }
    }
    return $extraction.ExitCode
  } finally {
    if (-not $extraction.HasExited) { try { $extraction.Kill(); [void]$extraction.WaitForExit(5000) } catch {} }
    $extraction.Dispose()
  }
}

function Install-PortableGit {
  $destination = Join-Path $Dir "git-win"
  $precedent = Join-Path $Dir "git-win-precedent"
  $prefixe = "$destination\"
  if (Get-Process bash -ErrorAction SilentlyContinue | Where-Object {
    $_.Path -and $_.Path.StartsWith($prefixe, [StringComparison]::OrdinalIgnoreCase)
  }) { throw "Git portable est utilise par un menu ouvert." }
  Say "Telechargement de Git portable (interface + outils, une seule fois) ..."
  $exe = Join-Path $W "git.7z.exe"
  $nom = ($PortableGitUrl -split '/')[-1]
  # Le cache evite un transfert. Seule l'empreinte de la COPIE privee fait foi.
  $cacheVerifie = $false
  if ($env:BALUCHON_CACHE) {
    $c = Join-Path $env:BALUCHON_CACHE "$PortableGitSha256.bin"
    $item = Get-Item -LiteralPath $c -Force -ErrorAction SilentlyContinue
    if ($item -and -not $item.PSIsContainer -and -not $item.LinkType) {
      try {
        Copy-Item -LiteralPath $c -Destination $exe -Force
        $cacheVerifie = (Sha $exe) -eq $PortableGitSha256
      } catch {}
    }
  }
  if ($cacheVerifie) {
    Say "Git portable : copie prechargee (empreinte verifiee)"
  } else {
    if ($env:BALUCHON_GIT_CACHE_SHA256) { throw "Git portable absent du cache verifie : preparation a reprendre." }
    Remove-Item -LiteralPath $exe -Force -ErrorAction SilentlyContinue
    try { Get $PortableGitUrl $exe } catch { throw "Telechargement de $nom impossible. Verifie la connexion a github.com puis relance." }
    if ((Sha $exe) -ne $PortableGitSha256) { throw "Empreinte invalide pour $nom." }
  }

  # Dossier voisin sur le meme volume : aucun remplacement avant validation du nouvel arbre.
  $stage = Join-Path $Dir ('.git-win-' + [guid]::NewGuid().ToString('N'))
  try {
    if ((Extraire-SansFenetre $exe $stage) -ne 0 -or -not (Test-GitPortable $stage)) {
      throw "Git portable mal extrait ou inexecutable."
    }
    $ancien = Get-Item -LiteralPath $destination -Force -ErrorAction SilentlyContinue
    if ($ancien) { Deplacer-ArbreGit $destination $precedent }
    $pose = $false
    try {
      [IO.Directory]::Move($stage, $destination)
      $pose = $true
      if (-not (Test-GitPortable $destination)) { throw "Git portable inexecutable apres la pose." }
    } catch {
      if ($ancien) { Retablir-GitPortable $destination $precedent $stage }
      elseif ($pose) { Effacer-ArbreGit $destination }
      throw
    }
    if ($ancien) { Effacer-ArbreGit $precedent }
  } finally {
    Effacer-ArbreGit $stage
  }
  Ok "Git portable verifie et installe"
}

function Assurer-GitPortable {
  Get-ChildItem -LiteralPath $Dir -Directory -Force | Where-Object {
    $_.Name -match '^\.git-win-[0-9a-f]{32}$'
  } | ForEach-Object { Effacer-ArbreGit $_.FullName }

  $destination = Join-Path $Dir 'git-win'
  $precedent = Join-Path $Dir 'git-win-precedent'
  $valide = Test-GitPortable $destination
  if (Get-Item -LiteralPath $precedent -Force -ErrorAction SilentlyContinue) {
    if ($valide) { Effacer-ArbreGit $precedent }
    else {
      # Une interruption peut avoir coupe l'echange. Retablir l'ancien nom avant tout nouvel essai.
      $stage = Join-Path $Dir ('.git-win-' + [guid]::NewGuid().ToString('N'))
      try { Retablir-GitPortable $destination $precedent $stage }
      finally { Effacer-ArbreGit $stage }
      $valide = Test-GitPortable $destination
    }
  }
  if ($valide) { Etape "outils" "deja"; return }
  Etape "outils" "debut"
  Install-PortableGit
  Etape "outils" "ok"
}
try { $verrou = Prendre-Verrou "Global\Baluchon-install" }
catch { Fail "Verrou d'installation inaccessible. Relance depuis le compte Windows habituel." }
if (-not $verrou) { Fail "Une installation Baluchon est deja en cours. Attends sa fin puis relance." }
try {
if (-not [IO.Path]::GetFileName($Dir)) { Fail "Le dossier d'installation doit etre sous la racine du volume." }
if ($env:BALUCHON_GIT_CACHE_SHA256 -and $env:BALUCHON_GIT_CACHE_SHA256 -cne $PortableGitSha256) {
  Fail "L'epingle Git de l'assistant differe de celle de l'installeur."
}
$racine = Get-Item -LiteralPath $Dir -Force -ErrorAction SilentlyContinue
if ($racine -and ($racine.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
  Fail "Le dossier d'installation est un lien Windows ($Dir). Choisis un dossier reel."
}
# Un depart precedent inacheve (fenetre fermee avant la derniere etape) : on le termine avant de reinstaller,
# pour repartir d'un Git portable verifie plutot que de reprendre un git-win que plus rien n'authentifie.
if ((Test-Path -LiteralPath "$Dir\.baluchon-a-finir") -and -not (Test-Path -LiteralPath "$Dir\.baluchon-install")) {
  if (-not (Finish-Depart) -and (Test-Path -LiteralPath "$Dir\git-win")) { Fail "Un depart precedent n'a pas pu finir ($Dir\git-win) : ferme les fenetres Baluchon et relance." }
}

[IO.Directory]::CreateDirectory($W) | Out-Null
[IO.Directory]::CreateDirectory($Dir) | Out-Null
Say "Installation de Baluchon dans $Dir"

$Bash = "$Dir\git-win\bin\bash.exe"

# TOUJOURS le ssh-keygen de Git portable (verifie a l'etape 1), jamais celui de Windows : le
# ssh-keygen de C:\Windows\System32\OpenSSH ne voit pas la fin d'un stdin redirige et attend
# indefiniment (mesure le 15/11/2026 sur Windows 11 : -Y verify bloque, celui de Git rend 0).
$SshKeygen = "$Dir\git-win\usr\bin\ssh-keygen.exe"
try { Assurer-GitPortable }
catch { Fail "Git portable : $($_.Exception.Message) Ferme les fenetres Baluchon puis relance." }

# --- 2) Sommes signees de la release, puis install.sh verifie -------------------------------
Get "$CcpDl/SHA256SUMS" "$W\SHA256SUMS"
Get "$CcpDl/SHA256SUMS.sig" "$W\SHA256SUMS.sig"
[IO.File]::WriteAllText("$W\allowed_signers", "$Signer`n")
# Les OCTETS exacts de SHA256SUMS doivent arriver sur stdin : un pipe PowerShell re-encode le texte
# (et cmd /c casse les guillemets imbriques), d'ou Process avec ecriture binaire directe dans stdin.
$psi = New-Object Diagnostics.ProcessStartInfo $SshKeygen
$psi.Arguments = "-Y verify -f `"$W\allowed_signers`" -I $SignerId -n file -s `"$W\SHA256SUMS.sig`""
$psi.UseShellExecute = $false
$psi.RedirectStandardInput = $true; $psi.RedirectStandardOutput = $true; $psi.RedirectStandardError = $true
$proc = [Diagnostics.Process]::Start($psi)
# Sorties lues en asynchrone AVANT d'ecrire stdin : aucun interblocage possible sur un tampon plein.
$outTask = $proc.StandardOutput.ReadToEndAsync(); $errTask = $proc.StandardError.ReadToEndAsync()
$bytes = [IO.File]::ReadAllBytes("$W\SHA256SUMS")
$proc.StandardInput.BaseStream.Write($bytes, 0, $bytes.Length); $proc.StandardInput.BaseStream.Flush(); $proc.StandardInput.Close()
# Une verification qui ne rend pas la main en 60 s est un ECHEC, jamais une attente sans fin.
if (-not $proc.WaitForExit(60000)) { try { $proc.Kill() } catch {}; Fail "Verification de signature bloquee (ssh-keygen) : installation annulee." }
$null = $outTask.Result; $null = $errTask.Result
if ($proc.ExitCode -ne 0) { Fail "Signature de la release INVALIDE : installation annulee." }
Ok "Release authentifiee (signature $SignerId)"

$want = $null
foreach ($line in Get-Content "$W\SHA256SUMS") {
  if ($line -match '^([0-9a-f]{64})\s+\*?install\.sh$') { $want = $Matches[1] }
}
if (-not $want) { Fail "install.sh absent de la release." }
Get "$CcpDl/install.sh" "$W\install.sh"
if ((Sha "$W\install.sh") -ne $want) { Fail "Empreinte invalide pour install.sh : installation annulee." }

# --- 3) Le reste : install.sh, par le bash de Git portable ----------------------------------
# Chemins en barres obliques (C:/Users/...) : compris par bash comme par Windows. Le script est lu par
# son CHEMIN dans le dossier prive $W, qui n'est connu que de nous (GUID).
$env:BALUCHON_DIR = $Dir -replace '\\', '/'
# Le menu demande (BALUCHON_OUVRIR_MENU=1) n'est PAS ouvert par install.sh : il le serait avant que les commandes
# .cmd et le PATH (etape 4) existent, et une fenetre fermee pendant le menu laissait une installation sans commande
# (mesure le 16/11/2026). Il est ouvert a la fin de ce script, par claude.cmd, qui sait finir un "Partir".
$ouvrirMenu = ($env:BALUCHON_OUVRIR_MENU -eq "1")
$env:BALUCHON_OUVRIR_MENU = "0"
# Le bash non-login ne lit pas /etc/profile. Le curl des Git recents est sous ucrt64, celui des
# anciens sous mingw64. Le ssh-keygen MSYS doit aussi preceder celui de System32 dans install.sh.
$cheminInitial = $env:Path
try {
  $env:Path = "$Dir\git-win\usr\bin;$Dir\git-win\ucrt64\bin;$Dir\git-win\mingw64\bin;$Dir\git-win\cmd;$cheminInitial"
  & $Bash --noprofile --norc ("$W\install.sh" -replace '\\', '/')
  $rc = $LASTEXITCODE
} finally {
  $env:Path = $cheminInitial
}
if ($ouvrirMenu) { $env:BALUCHON_OUVRIR_MENU = "1" } else { Remove-Item Env:BALUCHON_OUVRIR_MENU -ErrorAction SilentlyContinue }
# "Partir" a pu tout effacer pendant le menu : rien d'autre a poser. Derniere etape (git-win), relue.
if (-not (Test-Path "$Dir\.baluchon-install")) {
  if (Test-Path -LiteralPath "$Dir\.baluchon-a-finir") {
    if (Finish-Depart) { Write-Host "  OK Rien ne reste sur cet ordinateur." -ForegroundColor Green; Stop-Install $rc }
    Write-Host "  ! Il reste le dossier $Dir : ferme les fenetres Baluchon puis supprime-le a la main." -ForegroundColor Yellow
    Stop-Install 12
  }
  Stop-Install $rc
}
if ($rc -ne 0) { Fail "Installation interrompue (code $rc) : relance la meme commande." }
# install.sh a dit "fin ok" ; sous Windows la vraie fin est apres les commandes .cmd : l'appelant attend
# "commandes ok" de NOUS, ecrit plus bas, avant de considerer l'installation finie.

# --- 4) Commandes courtes et PATH -------------------------------------------------------------
$binDir = "$env:USERPROFILE\.local\bin"
[IO.Directory]::CreateDirectory($binDir) | Out-Null
# La derniere ligne ENCHAINE sur claude.cmd (pas de `call`) : cmd ne revient jamais lire cette commande,
# que "Partir" efface pendant le menu (sinon : "Le fichier de commandes est introuvable").
foreach ($n in @("baluchon", "ccp")) {
  Write-BaluchonCommand "$binDir\$n.cmd" "@`"$Dir\claude.cmd`" %*"
}
foreach ($n in @("baluchon1", "ccp1")) {
  Write-BaluchonCommand "$binDir\$n.cmd" "@set `"CC_PROFILE=2`" & `"$Dir\claude.cmd`" %*"
}
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if ($userPath -notlike "*$binDir*") {
  [Environment]::SetEnvironmentVariable("Path", "$userPath;$binDir", "User")
  Write-Host "$binDir ajoute au PATH (rouvre le terminal)." -ForegroundColor Yellow
}
} finally {
  $verrou.ReleaseMutex()
  $verrou.Dispose()
  # Le dossier temporaire ne contient que des fichiers. Ne jamais descendre dans un sous-dossier.
  if (Test-Path -LiteralPath $W -PathType Container) {
    $temporaire = Get-Item -LiteralPath $W -Force -ErrorAction SilentlyContinue
    if ($temporaire -and -not ($temporaire.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
      Get-ChildItem -LiteralPath $W -File -Force | Remove-Item -Force -ErrorAction SilentlyContinue
      try { [IO.Directory]::Delete($W, $false) } catch {}
    }
  }
}
Etape "commandes" "ok"
if ($ouvrirMenu) {
  # Le meme chemin que la commande `baluchon` : claude.cmd lance le menu, puis termine lui-meme un "Partir"
  # (git-win, dossier) et dit "Rien ne reste" ; son code de sortie est le notre. BALUCHON_DEPUIS_LIEN : le
  # menu sait qu'il vient du lien (question "cet ordinateur est-il a toi ?", Partir en tete sur un poste invite).
  $env:BALUCHON_DEPUIS_LIEN = "1"
  & "$Dir\claude.cmd"
  $rc = $LASTEXITCODE
  Remove-Item Env:BALUCHON_DEPUIS_LIEN -ErrorAction SilentlyContinue
  if (-not (Test-Path "$Dir\.baluchon-install")) { Stop-Install $rc }
}
Write-Host ""
Write-Host "OK. Rouvre un terminal et tape :  baluchon" -ForegroundColor Green
Write-Host "Tout est range dans $Dir (sessions comprises). Tout enlever : baluchon, puis Partir."
