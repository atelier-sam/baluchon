# Banc Linux (pwsh). Joue la fonction de production, avec un faux
# extracteur shell et un transport local. Le SFX Windows se joue sur la VM.
param(
  [string]$Racine = (Split-Path -Parent $PSScriptRoot),
  [ValidateSet('tout', 'git-inexecutable', 'nettoyage')] [string]$Essai = 'tout',
  # Script de demarrage d'une autre edition a eprouver avec l'installeur. Vide : cette partie ne se joue pas.
  [string]$Amorce = ''
)
$ErrorActionPreference = 'Stop'
$tokens = $null
$erreurs = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile(
  (Join-Path $Racine 'install.ps1'), [ref]$tokens, [ref]$erreurs)
if ($erreurs.Count -ne 0) { throw ($erreurs | Out-String) }
$fonctions = @('Sha', 'Tester-OutilGit', 'Test-GitPortable', 'Extraire-SansFenetre', 'Install-PortableGit', 'Assurer-GitPortable',
  'Deplacer-ArbreGit', 'Effacer-ArbreGit', 'Retablir-GitPortable', 'Write-BaluchonCommand', 'Prendre-Verrou')
foreach ($nom in $fonctions) {
  $definition = $ast.Find({
    param($n)
    $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom
  }, $false)
  if (-not $definition) { throw "fonction manquante : $nom" }
  . ([scriptblock]::Create($definition.Extent.Text))
}
# La fenetre elle-meme ne se voit que sous Windows ; ici, le lancement cache doit rester ecrit.
if (${function:Extraire-SansFenetre}.ToString() -notmatch "WindowStyle = 'Hidden'") { throw 'extraction avec fenetre' }
foreach ($variable in @('$PortableGitUrl', '$Signer')) {
  $pin = $ast.Find({
    param($n)
    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq $variable
  }, $false)
  . ([scriptblock]::Create($pin.Extent.Text))
}

function Fail($message) { throw $message }
function Say($message) {}
function Ok($message) {}
function Etape($code, $statut) {}
# Sur Linux, rm retire le lien sans suivre sa cible. Le rmdir de cmd reste a jouer sous Windows.
function Supprimer-DossierGit($chemin) {
  if ($chemin -ne $script:effacementBloque) {
    & rm -rf -- $chemin
    if ($LASTEXITCODE -ne 0) { throw "effacement impossible : $chemin" }
  }
}
function Get($url, $out) {
  $script:requetes.Add($url)
  if ($script:reponse -eq 'hors-ligne') { throw 'reseau indisponible' }
  Copy-Item -LiteralPath $script:reponse -Destination $out
}
function Exiger($condition, $message) { if (-not $condition) { throw $message } }

$base = Join-Path ([IO.Path]::GetTempPath()) "Baluchon essai $([char]0xE9) $([guid]::NewGuid().ToString('N'))"
$null = [IO.Directory]::CreateDirectory($base)
try {
  $lanceur = Join-Path $base 'baluchon.cmd'
  $commande = "@`"$base\claude.cmd`" %*"
  Write-BaluchonCommand $lanceur $commande
  $texte = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($lanceur))
  Exiger ($texte -ceq "@chcp 65001 >nul 2>&1`r`n$commande`r`n") "lanceur UTF-8 mal ecrit"
  Write-Output 'ok lanceur UTF-8'
  $fixture = Join-Path $base 'extracteur'
  @'
#!/bin/bash
set -eu
dest="${1#-o}"
mkdir -p "$dest/bin" "$dest/usr/bin"
printf '#!/bin/sh
printf "GNU bash, version temoin\\n"
' > "$dest/bin/bash.exe"
printf '#!/bin/sh
[ "$1" = -l ] && [ -s "$3" ] && printf "256 temoin (ED25519)\\n"
' > "$dest/usr/bin/ssh-keygen.exe"
chmod +x "$dest/bin/bash.exe" "$dest/usr/bin/ssh-keygen.exe"
'@ | Set-Content -LiteralPath $fixture -Encoding ascii
  & chmod +x $fixture
  $PortableGitSha256 = Sha $fixture
  $mauvais = Join-Path $base 'mauvais'
  Set-Content -LiteralPath $mauvais 'pas le fichier epingle'
  $env:BALUCHON_CACHE = Join-Path $base 'cache'
  $null = [IO.Directory]::CreateDirectory($env:BALUCHON_CACHE)
  $copie = Join-Path $env:BALUCHON_CACHE "$PortableGitSha256.bin"

  foreach ($cas in @('git-inexecutable', 'nettoyage')) {
    if ($Essai -ne 'tout' -and $Essai -ne $cas) { continue }
    $Dir = Join-Path $base $cas
    $W = Join-Path $base "$cas temporaire"
    $git = Join-Path $Dir 'git-win'
    $null = [IO.Directory]::CreateDirectory("$git/bin")
    $null = [IO.Directory]::CreateDirectory("$git/usr/bin")
    $null = [IO.Directory]::CreateDirectory($W)
    $script:requetes = [Collections.Generic.List[string]]::new()
    $script:reponse = $fixture
    if ($cas -eq 'git-inexecutable') {
      New-Item -ItemType File -Path "$git/bin/bash.exe", "$git/usr/bin/ssh-keygen.exe" | Out-Null
      Exiger (!(Test-GitPortable $git)) 'deux fichiers vides declarent Git operationnel'
    } else {
      $cible = Join-Path $base 'dossier-client'
      $null = [IO.Directory]::CreateDirectory($cible)
      Set-Content -LiteralPath "$cible/document" 'intact'
      Set-Content -LiteralPath "$git/document" 'ancien Git'
      New-Item -ItemType SymbolicLink -Path "$git/lien" -Target $cible | Out-Null
    }
    Install-PortableGit
    Exiger (Test-GitPortable $git) 'la repose ne produit pas un Git utilisable'
    if ($cas -eq 'nettoyage') {
      Exiger (@(Get-ChildItem -LiteralPath $Dir -Force).Count -eq 1) 'dossier Git residuel dans l installation'
      Exiger (@(Get-ChildItem -LiteralPath $base -Filter '*-git-recuperation-*' -Force).Count -eq 0) 'dossier Git residuel hors de l installation'
      Exiger ((Get-Content -LiteralPath "$cible/document") -eq 'intact') 'cible du lien modifiee'
    }
    Write-Output "ok $cas"
  }
  if ($Essai -ne 'tout') { return }

  $nomVerrou = 'Baluchon-essai-' + [guid]::NewGuid().ToString('N')
  $verrou = Prendre-Verrou $nomVerrou
  try {
    $def = ${function:Prendre-Verrou}.ToString()
    $resultat = & (Get-Process -Id $PID).Path -NoProfile -Command "function Prendre-Verrou {`n$def`n}; [bool](Prendre-Verrou '$nomVerrou')"
    Exiger ($resultat -eq 'False') 'deux installations ont pris le meme verrou'
  } finally { $verrou.ReleaseMutex(); $verrou.Dispose() }
  $verrou = Prendre-Verrou $nomVerrou
  Exiger ($null -ne $verrou) 'la reprise ne retrouve pas le verrou'
  $verrou.ReleaseMutex()
  $verrou.Dispose()
  Write-Output 'ok verrou et reprise'

  $Dir = Join-Path $base 'menu-ouvert'
  $W = Join-Path $base 'menu-temporaire'
  $git = Join-Path $Dir 'git-win'
  $null = [IO.Directory]::CreateDirectory($git)
  $null = [IO.Directory]::CreateDirectory($W)
  Set-Content -LiteralPath "$git/document" 'intact'
  $script:requetes.Clear()
  $erreur = & {
    # Le verrou de fichiers d'un vrai menu est verifie sur Windows. Ici seul le processus est simule.
    function Get-Process { [pscustomobject]@{ Path = "$git\usr\bin\bash.exe" } }
    try { Install-PortableGit } catch { $_.Exception.Message }
  }
  Exiger ($erreur -like '*menu ouvert*' -and $script:requetes.Count -eq 0) 'menu ouvert : extraction ou diagnostic inattendu'
  Exiger ((Get-Content -LiteralPath "$git/document") -eq 'intact') 'menu ouvert : fichier perdu'
  Install-PortableGit
  Exiger (Test-GitPortable $git) 'menu ferme : reprise impossible'
  Write-Output 'ok menu ouvert, puis reprise'

  $stage = Join-Path $Dir ('.git-win-' + [guid]::NewGuid().ToString('N'))
  $precedent = Join-Path $Dir 'git-win-precedent'
  $null = [IO.Directory]::CreateDirectory($stage)
  $null = [IO.Directory]::CreateDirectory($precedent)
  Set-Content -LiteralPath "$stage/document" 'preparation abandonnee'
  New-Item -ItemType SymbolicLink -Path "$stage/lien" -Target $cible | Out-Null
  $script:effacementBloque = $precedent
  Assurer-GitPortable
  Exiger (!(Test-Path -LiteralPath $stage)) 'preparation abandonnee non effacee'
  Exiger (Test-Path -LiteralPath $precedent) 'le banc ne simule pas le dossier verrouille'
  $script:effacementBloque = $null
  Assurer-GitPortable
  Exiger (!(Test-Path -LiteralPath $precedent)) 'effacement non retente au lancement suivant'
  Exiger ((Get-Content -LiteralPath "$cible/document") -eq 'intact') 'cible du lien de preparation modifiee'
  Write-Output 'ok nettoyage des restes et nouvel essai apres verrou'

  Set-Content -LiteralPath "$git/document" 'Git precedent'
  $erreur = & {
    $sonde = ${function:Test-GitPortable}
    function Test-GitPortable($racine) {
      if ($racine -eq $git) { return $false }
      & $sonde $racine
    }
    try { Install-PortableGit } catch { $_.Exception.Message }
  }
  Exiger ($erreur -like '*inexecutable apres la pose*') 'aucun echec de la sonde apres renommage'
  Exiger ((Get-Content -LiteralPath "$git/document") -eq 'Git precedent') 'le Git precedent ne retrouve pas son nom'
  Exiger (@(Get-ChildItem -LiteralPath $Dir -Force).Count -eq 1) 'un echec laisse un arbre Git'
  [IO.Directory]::Move($git, $precedent)
  $script:requetes.Clear()
  Assurer-GitPortable
  Exiger ((Get-Content -LiteralPath "$git/document") -eq 'Git precedent') 'Git absent non retabli apres interruption'
  Exiger ($script:requetes.Count -eq 0) 'reprise apres interruption : telechargement superflu'
  Write-Output 'ok restauration apres echec ou interruption'

  $bashLent = "$git/bin/bash.exe"
  @'
#!/bin/sh
sleep 6
printf "GNU bash, version temoin\n"
'@ | Set-Content -LiteralPath $bashLent -Encoding ascii
  $script:requetes.Clear()
  Assurer-GitPortable
  Exiger ($script:requetes.Count -eq 0) 'un Git lent a ete remplace'
  $erreur = & {
    # Reduire seulement l'attente de production pour eprouver son expiration sans attendre une minute.
    . ([scriptblock]::Create("function Tester-OutilGit {`n" + ${function:Tester-OutilGit}.ToString().Replace('60000', '100') + "`n}"))
    try { Assurer-GitPortable } catch { $_.Exception.Message }
  }
  Exiger ($erreur -like '*sonde Git ne repond pas*') 'expiration de sonde non remontee'
  Exiger ($script:requetes.Count -eq 0 -and (Test-Path -LiteralPath "$git/document")) 'expiration : Git existant remplace'
  Write-Output 'ok sonde lente et expiration sans remplacement'

  $condition = $ast.Find({
    param($n)
    $n -is [System.Management.Automation.Language.IfStatementAst] -and
      $n.Extent.Text.Contains('$env:BALUCHON_GIT_CACHE_SHA256 -cne $PortableGitSha256')
  }, $true)
  $verifierEpingle = [scriptblock]::Create($condition.Extent.Text)
  $env:BALUCHON_GIT_CACHE_SHA256 = $PortableGitSha256
  & $verifierEpingle
  $env:BALUCHON_GIT_CACHE_SHA256 = 'a' * 64
  $erreur = try { & $verifierEpingle } catch { $_.Exception.Message }
  Exiger ($erreur -like '*epingle Git*differe*') 'une epingle differente a ete acceptee'
  $env:BALUCHON_GIT_CACHE_SHA256 = ''
  Write-Output 'ok comparaison exacte de l epingle'

  if ($Amorce) {
  # L’amorce ne doit pas s'arreter sur le Git qu'elle doit faire reparer.
  $arbreAmorce = [System.Management.Automation.Language.Parser]::ParseFile(
    (Resolve-Path -LiteralPath $Amorce).Path, [ref]$tokens, [ref]$erreurs)
  if ($erreurs.Count -ne 0) { throw ($erreurs | Out-String) }
  foreach ($nom in @('Resolve-SshKeygen', 'Get-Empreinte')) {
    $definition = $arbreAmorce.Find({ param($n)
      $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $nom
    }, $false)
    . ([scriptblock]::Create($definition.Extent.Text))
  }
  $PublicSigner = $Signer
  $env:SystemRoot = Join-Path $base 'faux-windows'
  $systeme = Join-Path $env:SystemRoot 'System32/OpenSSH'
  $null = [IO.Directory]::CreateDirectory($systeme)
  New-Item -ItemType File -Path "$systeme/ssh-keygen.exe" -Force | Out-Null
  # Le faux ssh-keygen de l'extracteur ne repond qu'a -l -f et echoue donc a la sonde -lf.
  Exiger ((Resolve-SshKeygen $Dir "$W/amorce.pub") -eq "$systeme/ssh-keygen.exe") 'amorce arretee par le Git abime'
  $sshLent = "$git/usr/bin/ssh-keygen.exe"
  @'
#!/bin/sh
sleep 6
printf "256 SHA256:temoin (ED25519)\n"
'@ | Set-Content -LiteralPath $sshLent -Encoding ascii
  Exiger ((Resolve-SshKeygen $Dir "$W/amorce.pub") -eq $sshLent) 'amorce : repli premature lors d une sonde lente'
  Write-Output 'ok amorce et repli OpenSSH'
  }

  foreach ($cas in @('cache', 'cache-corrompu', 'cache-lien', 'sans-cache', 'cache-seul', 'cache-seul-valide', 'reprise-git-incomplet', 'reprise-git-fichier', 'injoignable', 'empreinte-invalide')) {
    $Dir = Join-Path $base "$cas installation"
    $W = Join-Path $base "$cas temporaire"
    $null = [IO.Directory]::CreateDirectory($W)
    $null = [IO.Directory]::CreateDirectory($Dir)
    Remove-Item -LiteralPath $copie -Force -ErrorAction SilentlyContinue
    $script:requetes = [Collections.Generic.List[string]]::new()
    $script:reponse = $fixture
    $refus = $null
    if ($cas -in @('cache', 'cache-seul-valide')) { Copy-Item -LiteralPath $fixture -Destination $copie; $script:reponse = 'hors-ligne' }
    if ($cas -eq 'cache-corrompu') { Copy-Item -LiteralPath $mauvais -Destination $copie }
    if ($cas -eq 'cache-lien') { New-Item -ItemType SymbolicLink -Path $copie -Target $fixture | Out-Null }
    if ($cas -eq 'reprise-git-incomplet') {
      $null = [IO.Directory]::CreateDirectory("$Dir/git-win/bin")
      New-Item -ItemType File -Path "$Dir/git-win/bin/bash.exe" | Out-Null
    }
    if ($cas -eq 'reprise-git-fichier') { Set-Content -LiteralPath "$Dir/git-win" 'a conserver' }
    if ($cas -in @('cache-seul', 'cache-seul-valide')) { $env:BALUCHON_GIT_CACHE_SHA256 = $PortableGitSha256 }
    if ($cas -eq 'cache-seul') { $refus = 'Git portable absent du cache' }
    if ($cas -eq 'injoignable') { $script:reponse = 'hors-ligne'; $refus = 'Telechargement de' }
    if ($cas -eq 'empreinte-invalide') { $script:reponse = $mauvais; $refus = 'Empreinte invalide' }
    $erreur = $null
    try { Install-PortableGit } catch { $erreur = $_.Exception.Message }
    if ($refus) {
      Exiger ($erreur -like "$refus*") "$cas, diagnostic inattendu : $erreur"
      Exiger (!(Test-Path -LiteralPath "$Dir/git-win")) "$cas a pose Git"
    } else {
      Exiger ($null -eq $erreur -and (Test-GitPortable "$Dir/git-win")) "$cas, extraction impossible : $erreur"
    }
    $env:BALUCHON_GIT_CACHE_SHA256 = ''
    $nombre = if ($cas -in @('cache','cache-seul','cache-seul-valide')) { 0 } else { 1 }
    Exiger ($script:requetes.Count -eq $nombre) "$cas, nombre de requetes inattendu"
    if ($nombre -gt 0) { Exiger ($script:requetes[0] -eq $PortableGitUrl) "$cas, URL non epinglee" }
    Write-Output "ok $cas"
  }
} finally {
  Remove-Item Env:BALUCHON_CACHE, Env:BALUCHON_GIT_CACHE_SHA256 -ErrorAction SilentlyContinue
  Remove-Item -LiteralPath $base -Recurse -Force
}
