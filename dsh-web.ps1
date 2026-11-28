param(
    [string]$Container = "deepseek-server",
    [int]$LocalPort = 13080,
    [int]$Port = 0,
    [Alias("HostName")][string]$TargetHost = "",
    [switch]$NoBrowser
)

$ErrorActionPreference = "Stop"

function Fail($msg, $hint) {
    Write-Host ""
    Write-Host "ERROR: $msg" -ForegroundColor Red
    if ($hint) {
        Write-Host ""
        Write-Host "Fix:" -ForegroundColor Yellow
        $hint | ForEach-Object { Write-Host "  $_" -ForegroundColor Yellow }
    }
    Write-Host ""
    exit 1
}

# ---------------------------------------------------------------- target resolution
# Without -Port we rely on the SSH alias in ~/.ssh/config.
# With -Port we build an explicit target, so the config file never needs editing.
$sysHost = "114.214.255.101"
$sysUser = "root"

if ($Port -gt 0) {
    if (-not $TargetHost) {
        # Read HostName straight from ~/.ssh/config. Using `ssh -G` here is
        # fragile: its stderr gets merged into the pipeline under
        # $ErrorActionPreference='Continue' and poisons the value.
        $TargetHost = $sysHost
        $cfgPath = Join-Path $env:USERPROFILE ".ssh\config"
        if (Test-Path $cfgPath) {
            $inBlock = $false
            foreach ($line in Get-Content $cfgPath) {
                $t = $line.Trim()
                if ($t -match '^Host\s+(.+)$') {
                    $inBlock = ($matches[1] -split '\s+') -contains $Container
                    continue
                }
                if ($inBlock -and $t -match '^HostName\s+(\S+)') { $TargetHost = $matches[1]; break }
            }
        }
    }
    $Target   = "$sysUser@$TargetHost"
    $SshBase  = @("-p", "$Port")
    $Desc     = "$Target port $Port"
} else {
    $Target   = $Container
    $SshBase  = @()
    $Desc     = "alias '$Container' (from ~/.ssh/config)"
}

Write-Host "target: $Desc" -ForegroundColor DarkGray

# ---------------------------------------------------------------- step 0: precheck
Write-Host "[0/4] Checking SSH ..." -ForegroundColor Cyan

# BatchMode=yes guarantees we never hang on a password prompt.
# Note: ssh writes failures to stderr, and with $ErrorActionPreference='Stop'
# PowerShell would turn that into a terminating error before our hints run.
# So we relax the preference locally and capture output via a temp file.
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$probe = & ssh @SshBase -o BatchMode=yes -o StrictHostKeyChecking=accept-new `
              $Target "hostname" 2>&1 | Out-String
$probeExit = $LASTEXITCODE
$ErrorActionPreference = $prevEap
$hostname = $probe.Trim()
$recovered = $false

if ($probeExit -ne 0) {
    $txt = $probe | Out-String

    if ($txt -match "Permission denied") {
        # The container was rebuilt: /root/.ssh is empty, so the key is gone.
        # Fall back to password auth and install the key ourselves.
        Write-Host ""
        Write-Host "      SSH key not accepted - container was probably rebuilt." -ForegroundColor Yellow
        Write-Host "      Falling back to password login to reinstall your key." -ForegroundColor Yellow
        Write-Host ""

        $pubKeyPath = Join-Path $env:USERPROFILE ".ssh\id_ed25519.pub"
        if (-not (Test-Path $pubKeyPath)) {
            Fail "Public key not found: $pubKeyPath" @(
                "Generate one first:",
                "    ssh-keygen -t ed25519"
            )
        }

        $pub = (Get-Content $pubKeyPath -Raw).Trim()
        $parts = $pub -split '\s+'
        $keyLine = "$($parts[0]) $($parts[1]) deepseek-server"

        Write-Host "      Container password will be requested now." -ForegroundColor Cyan
        Write-Host "      (This is the root password of the image, not your platform login.)" -ForegroundColor DarkGray
        Write-Host ""

        # Let ssh prompt on the real console. No BatchMode here.
        $installCmd = "mkdir -p /root/.ssh && chmod 700 /root/.ssh && " +
                      "(grep -qxF '$keyLine' /root/.ssh/authorized_keys 2>/dev/null || " +
                      "echo '$keyLine' >> /root/.ssh/authorized_keys) && " +
                      "chmod 600 /root/.ssh/authorized_keys && echo KEY_INSTALLED"
        & ssh @SshBase -o StrictHostKeyChecking=accept-new `
              -o NumberOfPasswordPrompts=2 $Target $installCmd
        $installExit = $LASTEXITCODE

        if ($installExit -ne 0) {
            Fail "Password login also failed." @(
                "Wrong password, or the container is not the one you expect.",
                "You can still install the key manually from JupyterLab Terminal:",
                "    Add your local public key to /root/.ssh/authorized_keys."
            )
        }

        # Re-run the probe to prove key auth now works.
        $ErrorActionPreference = 'Continue'
        $probe2 = & ssh @SshBase -o BatchMode=yes $Target "hostname" 2>&1 | Out-String
        $probeExit = $LASTEXITCODE
        $ErrorActionPreference = $prevEap

        if ($probeExit -ne 0) {
            Fail "Key was written but key auth still fails." @(
                "Check permissions inside the container:",
                "    ssh -p $Port $Target 'ls -ld /root/.ssh; ls -l /root/.ssh/authorized_keys'"
            )
        }
        Write-Host "      key installed, key auth works" -ForegroundColor Green
        $hostname = $probe2.Trim()

        # Successfully recovered: skip the remaining failure branches below.
        $probeExit = 0
        $recovered = $true
    }
    if ($probeExit -ne 0 -and -not $recovered -and $txt -match "Could not resolve hostname") {
        Fail "SSH alias '$Container' not found." @(
            "Add it to $env:USERPROFILE\.ssh\config :",
            "    Host $Container",
            "        HostName 114.214.255.101",
            "        User root",
            "        Port <external port from platform>"
        )
    }
    if ($probeExit -ne 0 -and -not $recovered -and $txt -match "REMOTE HOST IDENTIFICATION HAS CHANGED|Host key verification failed") {
        $hkHost = if ($Port -gt 0) { $TargetHost } else { $Container }
        $portTag = if ($Port -gt 0) { "[${hkHost}]:$Port" } else { $hkHost }
        Fail "SSH host key mismatch for $portTag." @(
            "This port now points to a different machine than before.",
            "That is expected when the platform recycles a port for a rebuilt container.",
            "",
            "If you trust the platform, remove the stale entry:",
            "    ssh-keygen -R `"$portTag`"",
            "Then run this script again.",
            "",
            "If you are unsure, verify the port on the platform first."
        )
    }
    if ($probeExit -ne 0 -and -not $recovered -and $txt -match "Connection refused|timed out|No route") {
        Fail "Cannot reach the container." @(
            "The external SSH port changes on every rebuild.",
            "Platform -> container list -> create port forward (22 / SSH),",
            "then update 'Port' in $env:USERPROFILE\.ssh\config for '$Container'."
        )
    }
    if ($probeExit -ne 0) {
        Fail "SSH failed: $txt"
    }
}
Write-Host "      connected to $hostname" -ForegroundColor Green

# ---------------------------------------------------------------- step 1: tunnel
Write-Host "[1/4] Starting SSH tunnel: localhost:$LocalPort -> container:3080 ..." -ForegroundColor Cyan

# Reuse an already-running tunnel if it still works.
$existing = Get-CimInstance Win32_Process -Filter "Name='ssh.exe'" |
    Where-Object { ($_.CommandLine -like "*127.0.0.1:$LocalPort`:127.0.0.1:3080*") -and ($_.CommandLine.EndsWith(" " + (($SshBase + @($Target)) -join " "))) }

if ($existing) {
    Write-Host "      reusing tunnel (PID $($existing.ProcessId -join ','))" -ForegroundColor Green
    $tunnel = $null
} else {
    $forward = "127.0.0.1:" + $LocalPort + ":127.0.0.1:3080"
    $tunnelArgs = @("-N", "-o", "BatchMode=yes", "-o", "ExitOnForwardFailure=yes", "-o", "ServerAliveInterval=30",
                    "-L", $forward) + $SshBase + @($Target)
    $tunnel = Start-Process ssh -ArgumentList $tunnelArgs -PassThru -WindowStyle Hidden

    Start-Sleep -Seconds 2
    if ($tunnel.HasExited) {
        Fail "Tunnel failed to start (localhost port $LocalPort is already in use)." @(
            "Pick another local port:",
            "    $($MyInvocation.MyCommand.Path) -LocalPort 13081" + $(if ($Port -gt 0) { " -Port $Port" } else { "" })
        )
    }
    Write-Host "      tunnel up (PID $($tunnel.Id))" -ForegroundColor Green
}

# ---------------------------------------------------------------- step 2: start DSH
Write-Host "[2/4] Starting DSH in container ..." -ForegroundColor Cyan

# Prefer the self-bootstrapping script: it installs Node+DSH into the PVC on
# first run, then just launches. Works with an empty PVC and a bare image.
$candidates = @(
    "/opt/dsh/bin/dsh-boot.sh",          # baked into the image
    "/home/jovyan/bishe/dsh-boot.sh"     # on the PVC
)
$script = $null
foreach ($c in $candidates) {
    $hit = & ssh @SshBase -o BatchMode=yes $Target "test -f $c && echo yes" 2>&1
    if (($hit | Out-String).Trim() -eq "yes") { $script = $c; break }
}

if (-not $script) {
    Fail "dsh-boot.sh not found in the container." @(
        "Looked for:",
        "    /opt/dsh/bin/dsh-boot.sh",
        "    /home/jovyan/bishe/dsh-boot.sh",
        "",
        "Copy dsh-boot.sh to the PVC and retry:",
        "    scp -P $Port dsh-boot.sh ${Target}:/home/jovyan/bishe/"
    )
}
Write-Host "      using $script" -ForegroundColor DarkGray

$out = & ssh @SshBase -o BatchMode=yes $Target "bash $script $LocalPort" 2>&1
$out | ForEach-Object { Write-Host "      $_" }

$url = ($out | Out-String | Select-String -Pattern 'https?://127\.0\.0\.1:(\d+)/\?token=\S+' -AllMatches).Matches.Value |
       Select-Object -Last 1

if (-not $url) {
    Fail "DSH did not return a URL." @(
        "Inspect the launcher and the log:",
        "    ssh @SshBase $Target 'bash $script --status'",
        "    ssh @SshBase $Target 'tail -n 40 /home/jovyan/bishe/.dsh-state/web.log'"
    )
}

# ---------------------------------------------------------------- step 3: verify through the tunnel
Write-Host "[3/4] Verifying through the tunnel ..." -ForegroundColor Cyan

# Invoke-WebRequest throws on non-2xx, so probe with the preference relaxed.
$prevEap = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
$ok = $false
for ($i = 1; $i -le 15; $i++) {
    try {
        $resp = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec 8
        if ($resp.StatusCode -eq 200) { $ok = $true; break }
    } catch {
        Start-Sleep -Milliseconds 800
    }
}
$ErrorActionPreference = $prevEap

if (-not $ok) {
    Fail "Tunnel is up but the page did not return HTTP 200." @(
        "Check that DSH is alive inside the container:",
        "    ssh @SshBase $Target 'bash $script --status'",
        "    ssh @SshBase $Target 'curl -s -o /dev/null -w ""%{http_code}\n"" http://127.0.0.1:3080/'",
        "(HTTP 401 there is normal - it means the service is running.)"
    )
}
Write-Host "      page OK (HTTP 200)" -ForegroundColor Green

# A bare localhost:$LocalPort URL is rejected with 401, so make that explicit.
$bare = "http://127.0.0.1:$LocalPort/"
$bareCode = "?"
$ErrorActionPreference = 'Continue'
try {
    $bareResp = Invoke-WebRequest -Uri $bare -UseBasicParsing -TimeoutSec 5
    $bareCode = "$($bareResp.StatusCode)"
} catch {
    $sc = $_.Exception.Response.StatusCode
    if ($sc) { $bareCode = "$([int]$sc)" } else { $bareCode = "no-response" }
}
$ErrorActionPreference = $prevEap

# ---------------------------------------------------------------- step 4: open
Write-Host "[4/4] Opening browser ..." -ForegroundColor Cyan

if (-not $NoBrowser) { Start-Process $url }

Write-Host ""
Write-Host "==========================================================" -ForegroundColor Green
Write-Host " DSH is ready. Open this EXACT url (token is required):" -ForegroundColor Green
Write-Host ""
Write-Host "   $url" -ForegroundColor White
Write-Host ""
Write-Host " Do NOT use http://127.0.0.1:$LocalPort/ alone - it returns $bareCode." -ForegroundColor Yellow
Write-Host " The token changes every restart, so never bookmark an old link." -ForegroundColor Yellow
Write-Host "==========================================================" -ForegroundColor Green
Write-Host ""

if ($tunnel) {
    Write-Host "Tunnel PID : $($tunnel.Id)" -ForegroundColor DarkGray
    Write-Host "Stop tunnel: Stop-Process -Id $($tunnel.Id)" -ForegroundColor DarkGray
}
$sshPrefix = if ($Port -gt 0) { "ssh -p $Port $Target" } else { "ssh $Container" }
Write-Host "Stop DSH   : $sshPrefix `"bash $script --stop`"" -ForegroundColor DarkGray
Write-Host "Status     : $sshPrefix `"bash $script --status`"" -ForegroundColor DarkGray
Write-Host "Re-run     : the running DSH is reused, but a new token is printed." -ForegroundColor DarkGray
