#Requires -Version 5.1

<#
.SYNOPSIS
在本机当前已连接的网卡上，在私有静态 IPv4 和 DHCP 之间切换。

.DESCRIPTION
只修改这台电脑自己的网卡地址、子网掩码、网关和 DNS。
不访问其他电脑，不修改 MAC，不设置代理，也不拦截流量。
#>

param(
    [switch]$SelfTest
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
if (Test-Path -LiteralPath 'variable:PSNativeCommandUseErrorActionPreference') {
    $PSNativeCommandUseErrorActionPreference = $false
}

$script:DefaultIp = '192.168.1.50'
$script:DefaultMask = '255.255.255.0'
$script:DefaultGateway = '192.168.1.1'
$script:DefaultDns = '192.168.1.1'

function Test-IPv4 {
    param([string]$Address)
    if ([string]::IsNullOrWhiteSpace($Address)) { return $false }
    $match = [regex]::Match($Address.Trim(), '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
    if (-not $match.Success) { return $false }
    for ($i = 1; $i -le 4; $i++) {
        $octet = [int]$match.Groups[$i].Value
        if ($octet -gt 255) { return $false }
    }
    return $true
}

function ConvertTo-IpBytes {
    param([string]$Address)
    if (-not (Test-IPv4 $Address)) { throw '不是 IPv4。' }
    $match = [regex]::Match($Address.Trim(), '^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$')
    $bytes = New-Object byte[] 4
    for ($i = 0; $i -lt 4; $i++) {
        # Decimal, including leading zeros. Do not use IPAddress.Parse: runtimes disagree on octal.
        $bytes[$i] = [byte]([int]$match.Groups[$i + 1].Value)
    }
    return $bytes
}

function ConvertTo-CanonicalIPv4 {
    param([string]$Address)
    $bytes = ConvertTo-IpBytes $Address
    return ('{0}.{1}.{2}.{3}' -f [int]$bytes[0], [int]$bytes[1], [int]$bytes[2], [int]$bytes[3])
}

function Get-IPv4Kind {
    param([string]$Address)
    $bytes = ConvertTo-IpBytes $Address
    $first = [int]$bytes[0]
    $second = [int]$bytes[1]
    if ($first -eq 10) { return 'Private' }
    if ($first -eq 172 -and $second -ge 16 -and $second -le 31) { return 'Private' }
    if ($first -eq 192 -and $second -eq 168) { return 'Private' }
    if ($first -eq 169 -and $second -eq 254) { return 'LinkLocal' }
    if ($first -eq 127) { return 'Loopback' }
    if ($first -eq 0) { return 'Unspecified' }
    if ($first -ge 224 -and $first -le 239) { return 'Multicast' }
    if ($first -ge 240) { return 'Reserved' }
    return 'Public'
}

function Get-MaskByteLength {
    param([int]$Value)
    if ($Value -eq 255) { return 8 }
    if ($Value -eq 254) { return 7 }
    if ($Value -eq 252) { return 6 }
    if ($Value -eq 248) { return 5 }
    if ($Value -eq 240) { return 4 }
    if ($Value -eq 224) { return 3 }
    if ($Value -eq 192) { return 2 }
    if ($Value -eq 128) { return 1 }
    if ($Value -eq 0) { return 0 }
    return -1
}

function Get-MaskPrefixLength {
    param([string]$Mask)
    if (-not (Test-IPv4 $Mask)) { return -1 }
    $bytes = ConvertTo-IpBytes $Mask
    $prefix = 0
    $seenPartial = $false
    foreach ($byte in $bytes) {
        $bits = Get-MaskByteLength -Value ([int]$byte)
        if ($bits -lt 0) { return -1 }
        if ($seenPartial -and $bits -ne 0) { return -1 }
        $prefix += $bits
        if ($bits -ne 8) { $seenPartial = $true }
    }
    return $prefix
}

function Test-UsableHostAddress {
    param([string]$Ip, [string]$Mask)
    $ipBytes = ConvertTo-IpBytes $Ip
    $maskBytes = ConvertTo-IpBytes $Mask
    $allHostZero = $true
    $allHostOne = $true
    for ($i = 0; $i -lt 4; $i++) {
        $hostMask = 255 - [int]$maskBytes[$i]
        $hostBits = ([int]$ipBytes[$i]) -band $hostMask
        if ($hostBits -ne 0) { $allHostZero = $false }
        if ($hostBits -ne $hostMask) { $allHostOne = $false }
    }
    if ($allHostZero) { return $false }
    if ($allHostOne) { return $false }
    return $true
}

function Test-SameSubnet {
    param([string]$Ip, [string]$Mask, [string]$Other)
    $ipBytes = ConvertTo-IpBytes $Ip
    $maskBytes = ConvertTo-IpBytes $Mask
    $otherBytes = ConvertTo-IpBytes $Other
    for ($i = 0; $i -lt 4; $i++) {
        $left = ([int]$ipBytes[$i]) -band ([int]$maskBytes[$i])
        $right = ([int]$otherBytes[$i]) -band ([int]$maskBytes[$i])
        if ($left -ne $right) { return $false }
    }
    return $true
}

function Test-DnsIPv4 {
    param([string]$Address)
    if (-not (Test-IPv4 $Address)) { return $false }
    $kind = Get-IPv4Kind $Address
    return ($kind -eq 'Private' -or $kind -eq 'Public')
}

function Test-StaticConfig {
    param(
        [string]$Ip,
        [string]$Mask,
        [string]$Gateway,
        [string]$Dns
    )

    $Ip = if ($null -eq $Ip) { '' } else { $Ip.Trim() }
    $Mask = if ($null -eq $Mask) { '' } else { $Mask.Trim() }
    $Gateway = if ($null -eq $Gateway) { '' } else { $Gateway.Trim() }
    $Dns = if ($null -eq $Dns) { '' } else { $Dns.Trim() }

    if (-not (Test-IPv4 $Ip)) {
        return '内网 IP 不是有效的 IPv4 地址。'
    }
    $ipKind = Get-IPv4Kind $Ip
    if ($ipKind -eq 'LinkLocal') {
        return '169.254 开头是链路本地地址，不能当作内网静态 IP。'
    }
    if ($ipKind -ne 'Private') {
        return '内网 IP 必须是私有地址（10.x、172.16–172.31、192.168）。公网、回环、组播和其他地址已拒绝。'
    }

    $prefix = Get-MaskPrefixLength $Mask
    if ($prefix -lt 8 -or $prefix -gt 30) {
        return '子网掩码必须是连续掩码，前缀长度 8 到 30（例如 255.255.255.0）。'
    }

    $canonicalIp = ConvertTo-CanonicalIPv4 $Ip
    $canonicalMask = ConvertTo-CanonicalIPv4 $Mask
    if (-not (Test-UsableHostAddress -Ip $canonicalIp -Mask $canonicalMask)) {
        return '这个内网 IP 是网段地址或广播地址，不能分配给本机。'
    }

    if (-not (Test-IPv4 $Gateway)) {
        return '网关不是有效的 IPv4 地址。'
    }
    $gatewayKind = Get-IPv4Kind $Gateway
    if ($gatewayKind -eq 'LinkLocal') {
        return '网关不能是链路本地地址。'
    }
    if ($gatewayKind -ne 'Private') {
        return '网关必须是私有地址（10.x、172.16–172.31、192.168）。'
    }
    $canonicalGateway = ConvertTo-CanonicalIPv4 $Gateway
    if (-not (Test-UsableHostAddress -Ip $canonicalGateway -Mask $canonicalMask)) {
        return '网关是网段地址或广播地址，不能使用。'
    }
    if ($canonicalGateway -eq $canonicalIp) {
        return '网关不能与内网 IP 相同。'
    }
    if (-not (Test-SameSubnet -Ip $canonicalIp -Mask $canonicalMask -Other $canonicalGateway)) {
        return '网关与内网 IP 不在同一子网。请检查子网掩码和网关。'
    }

    if (-not (Test-DnsIPv4 $Dns)) {
        return 'DNS 不是可用的 IPv4 地址。链路本地、回环、组播和保留地址已拒绝。'
    }
    return $null
}

function Test-Administrator {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-VirtualAdapterName {
    param([string]$Name, [string]$Description)
    $haystack = ($Name + ' ' + $Description).ToLowerInvariant()
    $words = @(
        'virtual', 'hyper-v', 'vmware', 'virtualbox', 'vpn', 'wintun',
        'tap-windows', 'loopback', 'bluetooth', 'vethernet', 'npcap',
        'wan miniport', 'kernel debug', 'teredo', 'isatap', 'pseudo'
    )
    foreach ($word in $words) {
        if ($haystack.Contains($word)) { return $true }
    }
    return $false
}

function Get-AdapterRank {
    param(
        [string]$Name,
        [string]$Description,
        [bool]$Physical,
        [bool]$HasGateway,
        [string[]]$IPv4
    )
    $rank = 100
    if ($Physical) { $rank -= 15 }
    if ($HasGateway) { $rank -= 40 }
    foreach ($ip in $IPv4) {
        if ((Get-IPv4Kind $ip) -eq 'Private') {
            $rank -= 20
            break
        }
    }
    if (Test-VirtualAdapterName -Name $Name -Description $Description) {
        $rank += 50
    }
    if ($Name -match '以太网|本地连接|Ethernet|Local Area Connection') {
        $rank -= 5
    }
    return $rank
}

function Get-ConnectedAdapters {
    $adapters = @(Get-CimInstance -ClassName Win32_NetworkAdapter -ErrorAction Stop)
    $configs = @(Get-CimInstance -ClassName Win32_NetworkAdapterConfiguration -ErrorAction Stop)
    $configByIndex = @{}
    foreach ($config in $configs) {
        $configByIndex[[string]$config.Index] = $config
    }

    $result = New-Object System.Collections.Generic.List[object]
    foreach ($adapter in $adapters) {
        if ($adapter.NetConnectionStatus -ne 2) { continue }
        $name = [string]$adapter.NetConnectionID
        if ([string]::IsNullOrWhiteSpace($name)) { continue }

        $config = $null
        $key = [string]$adapter.Index
        if ($configByIndex.ContainsKey($key)) {
            $config = $configByIndex[$key]
        }

        $ipList = New-Object System.Collections.Generic.List[string]
        $hasGateway = $false
        $dhcp = $false
        if ($null -ne $config) {
            if ($config.DHCPEnabled) { $dhcp = $true }
            if ($null -ne $config.IPAddress) {
                foreach ($candidate in @($config.IPAddress)) {
                    $text = [string]$candidate
                    if (Test-IPv4 $text) {
                        [void]$ipList.Add((ConvertTo-CanonicalIPv4 $text))
                    }
                }
            }
            if ($null -ne $config.DefaultIPGateway) {
                foreach ($candidate in @($config.DefaultIPGateway)) {
                    if (Test-IPv4 ([string]$candidate)) {
                        $hasGateway = $true
                        break
                    }
                }
            }
        }

        $description = [string]$adapter.Description
        $ipv4 = $ipList.ToArray()
        $physical = $false
        if ($adapter.PhysicalAdapter) { $physical = $true }
        [void]$result.Add([pscustomobject]@{
            Name = $name
            Description = $description
            IPv4 = $ipv4
            Dhcp = $dhcp
            Rank = Get-AdapterRank -Name $name -Description $description -Physical $physical -HasGateway $hasGateway -IPv4 $ipv4
        })
    }
    return $result.ToArray()
}

function Get-AdapterByName {
    param([string]$Name)
    foreach ($adapter in @(Get-ConnectedAdapters)) {
        if ($adapter.Name -eq $Name) { return $adapter }
    }
    return $null
}

function Format-AdapterIPv4 {
    param($Adapter)
    if (-not $Adapter) { return '（未能读取）' }
    $mode = '静态'
    if ($Adapter.Dhcp) { $mode = '自动获取' }
    $ips = @($Adapter.IPv4 | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    if ($ips.Count -eq 0) { return "（无 IPv4，$mode）" }
    return ('{0}（{1}）' -f ($ips -join '，'), $mode)
}

function Format-CommandOutput {
    param([string]$Text)
    if ([string]::IsNullOrWhiteSpace($Text)) { return 'netsh 没有返回说明。' }
    $clean = $Text.Trim()
    if ($clean.Length -gt 500) { return $clean.Substring(0, 500) }
    return $clean
}

function Invoke-Netsh {
    param([Parameter(Mandatory = $true)][string[]]$ArgumentList)
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $netsh = 'netsh.exe'
        if (-not [string]::IsNullOrWhiteSpace($env:SystemRoot)) {
            $candidate = Join-Path $env:SystemRoot 'System32\netsh.exe'
            if (Test-Path -LiteralPath $candidate) { $netsh = $candidate }
        }
        $output = & $netsh @ArgumentList 2>&1
        $code = $LASTEXITCODE
        if ($null -eq $code) { $code = 1 }
        $text = ''
        if ($null -ne $output) {
            $text = (($output | ForEach-Object { "$_" }) -join [Environment]::NewLine).Trim()
        }
        return [pscustomobject]@{ ExitCode = [int]$code; Output = $text }
    } catch {
        return [pscustomobject]@{ ExitCode = 1; Output = "$_" }
    } finally {
        $ErrorActionPreference = $previous
    }
}

function Invoke-StaticAddressChange {
    param(
        [string]$Name,
        [string]$Ip,
        [string]$Mask,
        [string]$Gateway,
        [string]$Dns
    )
    $address = Invoke-Netsh -ArgumentList @(
        'interface', 'ipv4', 'set', 'address',
        "name=$Name",
        'source=static',
        "address=$Ip",
        "mask=$Mask",
        "gateway=$Gateway",
        'gwmetric=1'
    )
    $dnsResult = $null
    if ($address.ExitCode -eq 0) {
        $dnsResult = Invoke-Netsh -ArgumentList @(
            'interface', 'ipv4', 'set', 'dnsservers',
            "name=$Name",
            'source=static',
            "address=$Dns",
            'register=primary',
            'validate=no'
        )
    }
    $dnsExit = -1
    $dnsOutput = ''
    if ($null -ne $dnsResult) {
        $dnsExit = [int]$dnsResult.ExitCode
        $dnsOutput = [string]$dnsResult.Output
    }
    return [pscustomobject]@{
        AddressExit = [int]$address.ExitCode
        AddressOutput = [string]$address.Output
        DnsExit = $dnsExit
        DnsOutput = $dnsOutput
    }
}

function Invoke-DhcpAddressChange {
    param([string]$Name)
    $address = Invoke-Netsh -ArgumentList @(
        'interface', 'ipv4', 'set', 'address',
        "name=$Name",
        'source=dhcp'
    )
    $dnsResult = $null
    if ($address.ExitCode -eq 0) {
        $dnsResult = Invoke-Netsh -ArgumentList @(
            'interface', 'ipv4', 'set', 'dnsservers',
            "name=$Name",
            'source=dhcp'
        )
    }
    $dnsExit = -1
    $dnsOutput = ''
    if ($null -ne $dnsResult) {
        $dnsExit = [int]$dnsResult.ExitCode
        $dnsOutput = [string]$dnsResult.Output
    }
    return [pscustomobject]@{
        AddressExit = [int]$address.ExitCode
        AddressOutput = [string]$address.Output
        DnsExit = $dnsExit
        DnsOutput = $dnsOutput
    }
}

function Test-NeedsDhcpHint {
    param($Adapter)
    if (-not $Adapter) { return $true }
    foreach ($ip in @($Adapter.IPv4)) {
        if ([string]::IsNullOrWhiteSpace($ip)) { continue }
        $kind = Get-IPv4Kind $ip
        if ($kind -eq 'Private' -or $kind -eq 'Public') { return $false }
    }
    return $true
}

function Wait-ForAdapter {
    param(
        [string]$Name,
        [string]$ExpectedIp,
        [int]$TimeoutSeconds
    )
    $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
    $last = $null
    while ($true) {
        $last = Get-AdapterByName -Name $Name
        if ($last) {
            if (-not [string]::IsNullOrWhiteSpace($ExpectedIp)) {
                if (@($last.IPv4) -contains $ExpectedIp) { return $last }
            } elseif (-not (Test-NeedsDhcpHint $last)) {
                return $last
            }
        }
        if ((Get-Date) -ge $deadline) { return $last }
        [System.Windows.Forms.Application]::DoEvents()
        Start-Sleep -Milliseconds 400
    }
}

function New-FieldLabel {
    param([string]$Text, [int]$Top)
    $label = New-Object System.Windows.Forms.Label
    $label.Text = $Text
    $label.AutoEllipsis = $true
    $label.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $label.Location = New-Object System.Drawing.Point(12, ($Top + 3))
    $label.Size = New-Object System.Drawing.Size(104, 22)
    [void]$script:form.Controls.Add($label)
    return $label
}

function New-FieldBox {
    param([string]$Text, [int]$Top, [int]$Width = 336)
    $box = New-Object System.Windows.Forms.TextBox
    $box.Text = $Text
    $box.Location = New-Object System.Drawing.Point(120, $Top)
    $box.Size = New-Object System.Drawing.Size($Width, 24)
    [void]$script:form.Controls.Add($box)
    return $box
}

function Get-UiFont {
    $installed = New-Object System.Drawing.Text.InstalledFontCollection
    $names = @($installed.Families | ForEach-Object { $_.Name })
    foreach ($candidate in @('Microsoft YaHei UI', 'Microsoft YaHei', 'Segoe UI')) {
        if ($names -contains $candidate) {
            return New-Object System.Drawing.Font($candidate, 9)
        }
    }
    try {
        return New-Object System.Drawing.Font('Segoe UI', 9)
    } catch {
        return [System.Drawing.SystemFonts]::MessageBoxFont
    }
}

function Get-SelectedAdapterName {
    if ($null -eq $script:combo -or $null -eq $script:combo.SelectedItem) { return $null }
    $display = [string]$script:combo.SelectedItem
    if (-not $script:adaptersByDisplay.ContainsKey($display)) { return $null }
    return [string]$script:adaptersByDisplay[$display]
}

function Update-ActionButtons {
    $enabled = $script:isAdmin -and $script:hasAdapter -and -not $script:busy
    $script:btnStatic.Enabled = $enabled
    $script:btnDhcp.Enabled = $enabled
    $script:btnRefresh.Enabled = -not $script:busy
    $script:combo.Enabled = -not $script:busy
}

function Update-CurrentIpDisplay {
    $name = Get-SelectedAdapterName
    if ([string]::IsNullOrWhiteSpace($name)) {
        $script:txtCurrent.Text = '没有已连接的网卡'
        return
    }
    try {
        $adapter = Get-AdapterByName -Name $name
    } catch {
        $script:txtCurrent.Text = '读取 IPv4 失败'
        return
    }
    if (-not $adapter) {
        $script:txtCurrent.Text = '网卡已断开'
        return
    }
    $script:txtCurrent.Text = Format-AdapterIPv4 $adapter
}

function Update-AdapterList {
    $previous = Get-SelectedAdapterName
    $adapters = @()
    try {
        $adapters = @(Get-ConnectedAdapters | Sort-Object -Property Rank, Name)
    } catch {
        $script:hasAdapter = $false
        $script:suspendEvents = $true
        $script:combo.Items.Clear()
        $script:suspendEvents = $false
        $script:txtCurrent.Text = '读取网卡失败'
        $script:lblResult.Text = "$_"
        Update-ActionButtons
        return
    }

    $script:adaptersByDisplay = @{}
    $script:suspendEvents = $true
    $script:combo.Items.Clear()
    $selectIndex = -1
    $index = 0
    foreach ($adapter in $adapters) {
        $display = $adapter.Name
        if (-not [string]::IsNullOrWhiteSpace($adapter.Description) -and $adapter.Description -ne $adapter.Name) {
            $display = $adapter.Name + '  —  ' + $adapter.Description
        }
        [void]$script:combo.Items.Add($display)
        $script:adaptersByDisplay[$display] = $adapter.Name
        if ($previous -and $adapter.Name -eq $previous) { $selectIndex = $index }
        $index++
    }
    $script:hasAdapter = ($script:combo.Items.Count -gt 0)
    if ($script:hasAdapter) {
        if ($selectIndex -lt 0) { $selectIndex = 0 }
        $script:combo.SelectedIndex = $selectIndex
    }
    $script:suspendEvents = $false
    Update-CurrentIpDisplay
    Update-ActionButtons
}

function Show-Notice {
    param([string]$Text, [string]$Icon)
    $script:lblResult.Text = $Text
    $iconValue = [System.Windows.Forms.MessageBoxIcon]::Information
    if ($Icon -eq 'Warning') {
        $iconValue = [System.Windows.Forms.MessageBoxIcon]::Warning
    } elseif ($Icon -eq 'Error') {
        $iconValue = [System.Windows.Forms.MessageBoxIcon]::Error
    }
    [void][System.Windows.Forms.MessageBox]::Show(
        $script:form,
        $Text,
        '局域网 IP 切换',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        $iconValue)
}

function Apply-Static {
    $name = Get-SelectedAdapterName
    if ([string]::IsNullOrWhiteSpace($name)) {
        Show-Notice -Text '请先选择当前已连接的网卡。' -Icon 'Warning'
        return
    }

    # 校验失败时不会调用 netsh。
    $problem = Test-StaticConfig -Ip $script:txtIp.Text -Mask $script:txtMask.Text -Gateway $script:txtGateway.Text -Dns $script:txtDns.Text
    if (-not [string]::IsNullOrEmpty($problem)) {
        Show-Notice -Text $problem -Icon 'Warning'
        return
    }

    $ip = ConvertTo-CanonicalIPv4 $script:txtIp.Text
    $mask = ConvertTo-CanonicalIPv4 $script:txtMask.Text
    $gateway = ConvertTo-CanonicalIPv4 $script:txtGateway.Text
    $dns = ConvertTo-CanonicalIPv4 $script:txtDns.Text
    $script:txtIp.Text = $ip
    $script:txtMask.Text = $mask
    $script:txtGateway.Text = $gateway
    $script:txtDns.Text = $dns

    $before = Format-AdapterIPv4 (Get-AdapterByName -Name $name)
    $nl = [Environment]::NewLine
    $script:lblResult.Text = '正在设置静态地址…' + $nl + '操作前：' + $before
    [System.Windows.Forms.Application]::DoEvents()

    $result = Invoke-StaticAddressChange -Name $name -Ip $ip -Mask $mask -Gateway $gateway -Dns $dns
    $afterAdapter = Wait-ForAdapter -Name $name -ExpectedIp $ip -TimeoutSeconds 4
    $after = Format-AdapterIPv4 $afterAdapter
    $script:txtCurrent.Text = $after
    $summary = '操作前：' + $before + $nl + '操作后：' + $after

    if ($result.AddressExit -ne 0) {
        Show-Notice -Text ('没有改成静态地址。' + $nl + (Format-CommandOutput $result.AddressOutput) + $nl + $summary) -Icon 'Error'
        return
    }
    if ($result.DnsExit -ne 0) {
        Show-Notice -Text ('IPv4 已写入，但 DNS 没有改成。' + $nl + (Format-CommandOutput $result.DnsOutput) + $nl + $summary) -Icon 'Error'
        return
    }
    $script:lblResult.Text = '已设为静态地址。' + $nl + $summary
}

function Apply-Dhcp {
    $name = Get-SelectedAdapterName
    if ([string]::IsNullOrWhiteSpace($name)) {
        Show-Notice -Text '请先选择当前已连接的网卡。' -Icon 'Warning'
        return
    }

    $before = Format-AdapterIPv4 (Get-AdapterByName -Name $name)
    $nl = [Environment]::NewLine
    $script:lblResult.Text = '正在恢复自动获取…' + $nl + '操作前：' + $before
    [System.Windows.Forms.Application]::DoEvents()

    $result = Invoke-DhcpAddressChange -Name $name
    $afterAdapter = Wait-ForAdapter -Name $name -ExpectedIp '' -TimeoutSeconds 8
    $after = Format-AdapterIPv4 $afterAdapter
    $script:txtCurrent.Text = $after
    $hint = ''
    if (Test-NeedsDhcpHint $afterAdapter) {
        $hint = $nl + '还没有拿到可用地址。请检查网线或 Wi-Fi，并确认局域网里有 DHCP。'
    }
    $summary = '操作前：' + $before + $nl + '操作后：' + $after + $hint

    if ($result.AddressExit -ne 0) {
        Show-Notice -Text ('没有改回自动获取。' + $nl + (Format-CommandOutput $result.AddressOutput) + $nl + $summary) -Icon 'Error'
        return
    }
    if ($result.DnsExit -ne 0) {
        Show-Notice -Text ('地址已改回自动获取，但 DNS 没有改回。' + $nl + (Format-CommandOutput $result.DnsOutput) + $nl + $summary) -Icon 'Error'
        return
    }
    $script:lblResult.Text = '已恢复自动获取。' + $nl + $summary
}

function Invoke-Guarded {
    param([scriptblock]$Action)
    if ($script:busy) { return }
    if (-not $script:isAdmin) {
        Show-Notice -Text '当前没有管理员权限。请关闭窗口，右键 LanIpSwitcher.bat，选择「以管理员身份运行」。' -Icon 'Warning'
        return
    }
    $script:busy = $true
    $script:form.UseWaitCursor = $true
    $script:form.Cursor = [System.Windows.Forms.Cursors]::WaitCursor
    Update-ActionButtons
    try {
        & $Action
    } catch {
        Show-Notice -Text ('修改失败。' + [Environment]::NewLine + "$_") -Icon 'Error'
    } finally {
        $script:busy = $false
        $script:form.UseWaitCursor = $false
        $script:form.Cursor = [System.Windows.Forms.Cursors]::Default
        Update-ActionButtons
    }
}

function Start-Switcher {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing

    # Absolute coordinates. Leave DPI virtualization to Windows so the layout does not shrink on a high-DPI screen.
    try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch {}
    [System.Windows.Forms.Application]::EnableVisualStyles()

    $script:suspendEvents = $false
    $script:busy = $false
    $script:isAdmin = $false
    $script:hasAdapter = $false
    $script:adaptersByDisplay = @{}

    $script:form = New-Object System.Windows.Forms.Form
    $script:form.Text = '局域网 IP 切换'
    $script:form.Font = Get-UiFont
    $script:form.FormBorderStyle = [System.Windows.Forms.FormBorderStyle]::FixedDialog
    $script:form.MaximizeBox = $false
    $script:form.MinimizeBox = $true
    $script:form.StartPosition = [System.Windows.Forms.FormStartPosition]::CenterScreen
    $script:form.ClientSize = New-Object System.Drawing.Size(468, 450)
    $script:form.AutoScaleMode = [System.Windows.Forms.AutoScaleMode]::None

    $script:lblAdmin = New-Object System.Windows.Forms.Label
    $script:lblAdmin.AutoSize = $false
    $script:lblAdmin.Location = New-Object System.Drawing.Point(12, 12)
    $script:lblAdmin.Size = New-Object System.Drawing.Size(444, 68)
    $script:lblAdmin.TextAlign = [System.Drawing.ContentAlignment]::MiddleLeft
    $script:lblAdmin.Padding = New-Object System.Windows.Forms.Padding(8, 6, 8, 6)
    [void]$script:form.Controls.Add($script:lblAdmin)

    [void](New-FieldLabel -Text '当前网卡' -Top 88)
    $script:combo = New-Object System.Windows.Forms.ComboBox
    $script:combo.DropDownStyle = [System.Windows.Forms.ComboBoxStyle]::DropDownList
    $script:combo.Location = New-Object System.Drawing.Point(120, 88)
    $script:combo.Size = New-Object System.Drawing.Size(336, 24)
    $script:combo.DropDownWidth = 420
    [void]$script:form.Controls.Add($script:combo)

    [void](New-FieldLabel -Text '当前 IPv4' -Top 122)
    $script:txtCurrent = New-FieldBox -Text '' -Top 122 -Width 248
    $script:txtCurrent.ReadOnly = $true
    $script:txtCurrent.TabStop = $false
    $script:txtCurrent.BackColor = [System.Drawing.Color]::FromArgb(245, 245, 245)

    $script:btnRefresh = New-Object System.Windows.Forms.Button
    $script:btnRefresh.Text = '刷新'
    $script:btnRefresh.Location = New-Object System.Drawing.Point(376, 120)
    $script:btnRefresh.Size = New-Object System.Drawing.Size(80, 28)
    [void]$script:form.Controls.Add($script:btnRefresh)

    [void](New-FieldLabel -Text '内网 IP' -Top 156)
    $script:txtIp = New-FieldBox -Text $script:DefaultIp -Top 156
    [void](New-FieldLabel -Text '子网掩码' -Top 190)
    $script:txtMask = New-FieldBox -Text $script:DefaultMask -Top 190
    [void](New-FieldLabel -Text '网关' -Top 224)
    $script:txtGateway = New-FieldBox -Text $script:DefaultGateway -Top 224
    [void](New-FieldLabel -Text 'DNS' -Top 258)
    $script:txtDns = New-FieldBox -Text $script:DefaultDns -Top 258

    $script:btnStatic = New-Object System.Windows.Forms.Button
    $script:btnStatic.Text = '一键设为静态'
    $script:btnStatic.Location = New-Object System.Drawing.Point(120, 294)
    $script:btnStatic.Size = New-Object System.Drawing.Size(160, 32)
    [void]$script:form.Controls.Add($script:btnStatic)

    $script:btnDhcp = New-Object System.Windows.Forms.Button
    $script:btnDhcp.Text = '恢复自动获取'
    $script:btnDhcp.Location = New-Object System.Drawing.Point(296, 294)
    $script:btnDhcp.Size = New-Object System.Drawing.Size(160, 32)
    [void]$script:form.Controls.Add($script:btnDhcp)

    $script:lblResult = New-Object System.Windows.Forms.Label
    $script:lblResult.AutoSize = $false
    $script:lblResult.Location = New-Object System.Drawing.Point(12, 338)
    $script:lblResult.Size = New-Object System.Drawing.Size(444, 100)
    $script:lblResult.TextAlign = [System.Drawing.ContentAlignment]::TopLeft
    $script:lblResult.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
    $script:lblResult.BackColor = [System.Drawing.Color]::FromArgb(245, 245, 245)
    $script:lblResult.Padding = New-Object System.Windows.Forms.Padding(8)
    $script:lblResult.Text = '尚未修改。上方显示的是当前 IPv4。'
    [void]$script:form.Controls.Add($script:lblResult)

    $script:isAdmin = Test-Administrator
    if ($script:isAdmin) {
        $script:lblAdmin.BackColor = [System.Drawing.Color]::FromArgb(232, 245, 233)
        $script:lblAdmin.ForeColor = [System.Drawing.Color]::FromArgb(27, 94, 32)
        $script:lblAdmin.Text = '已获得管理员权限。此操作只修改本机当前网卡的 IPv4。'
    } else {
        $script:lblAdmin.BackColor = [System.Drawing.Color]::FromArgb(255, 235, 238)
        $script:lblAdmin.ForeColor = [System.Drawing.Color]::FromArgb(183, 28, 28)
        $script:lblAdmin.Text = '当前没有管理员权限，不能修改网卡。请关闭后右键 LanIpSwitcher.bat，选择「以管理员身份运行」。'
    }

    $script:combo.Add_SelectedIndexChanged({
        if ($script:suspendEvents) { return }
        Update-CurrentIpDisplay
    })
    $script:btnRefresh.Add_Click({ Update-AdapterList })
    $script:btnStatic.Add_Click({ Invoke-Guarded -Action { Apply-Static } })
    $script:btnDhcp.Add_Click({ Invoke-Guarded -Action { Apply-Dhcp } })
    $script:form.Add_FormClosing({
        param($sender, $e)
        if ($script:busy) { $e.Cancel = $true }
    })

    Update-AdapterList
    [void]$script:form.ShowDialog()
}

function Start-StaRelaunch {
    if ([Threading.Thread]::CurrentThread.GetApartmentState() -eq 'STA') {
        return $false
    }
    if ($env:LAN_IP_SWITCHER_RELAUNCHED -eq '1') {
        throw '窗口需要 STA 模式，但重新启动后仍不是 STA。请用 LanIpSwitcher.bat 打开。'
    }
    $env:LAN_IP_SWITCHER_RELAUNCHED = '1'
    $hostExe = Join-Path $PSHOME 'powershell.exe'
    if (-not (Test-Path -LiteralPath $hostExe)) {
        $hostExe = Join-Path $PSHOME 'pwsh.exe'
    }
    Start-Process -FilePath $hostExe -ArgumentList @(
        '-NoProfile', '-ExecutionPolicy', 'Bypass', '-STA', '-WindowStyle', 'Hidden', '-File', $PSCommandPath
    ) | Out-Null
    return $true
}

function New-SelfTestCase {
    param([string]$Ip, [string]$Mask, [string]$Gateway, [string]$Dns, [string]$Like)
    return [pscustomobject]@{
        Ip = $Ip
        Mask = $Mask
        Gateway = $Gateway
        Dns = $Dns
        Like = $Like
    }
}

function Add-SelfTestFailure {
    param([string]$Text)
    [void]$script:SelfTestFailures.Add($Text)
}

function Assert-Accepted {
    param($Case)
    $message = Test-StaticConfig -Ip $Case.Ip -Mask $Case.Mask -Gateway $Case.Gateway -Dns $Case.Dns
    if (-not [string]::IsNullOrEmpty($message)) {
        Add-SelfTestFailure ("ACCEPTED $($Case.Ip) $($Case.Mask) $($Case.Gateway) $($Case.Dns) :: $message")
    }
}

function Assert-Rejected {
    param($Case)
    $message = Test-StaticConfig -Ip $Case.Ip -Mask $Case.Mask -Gateway $Case.Gateway -Dns $Case.Dns
    if ([string]::IsNullOrEmpty($message)) {
        Add-SelfTestFailure ("REJECT expected $($Case.Ip) $($Case.Mask) $($Case.Gateway) $($Case.Dns)")
        return
    }
    if (-not [string]::IsNullOrEmpty($Case.Like) -and $message -notlike $Case.Like) {
        Add-SelfTestFailure ("REJECT text $($Case.Ip) :: $message")
    }
}

function Invoke-SelfTest {
    $script:SelfTestFailures = New-Object System.Collections.Generic.List[string]
    if ($script:DefaultIp -ne '192.168.1.50' -or
        $script:DefaultMask -ne '255.255.255.0' -or
        $script:DefaultGateway -ne '192.168.1.1' -or
        $script:DefaultDns -ne '192.168.1.1') {
        Add-SelfTestFailure 'defaults drifted from 192.168.1.50/24 via 192.168.1.1'
    }

    $kinds = @{
        '10.0.0.1' = 'Private'
        '10.255.255.254' = 'Private'
        '9.255.255.255' = 'Public'
        '11.0.0.1' = 'Public'
        '172.15.255.255' = 'Public'
        '172.16.0.1' = 'Private'
        '172.31.255.254' = 'Private'
        '172.32.0.1' = 'Public'
        '192.167.255.255' = 'Public'
        '192.168.0.1' = 'Private'
        '192.168.255.254' = 'Private'
        '192.169.0.1' = 'Public'
        '169.254.1.1' = 'LinkLocal'
        '169.253.1.1' = 'Public'
        '127.0.0.1' = 'Loopback'
        '0.0.0.0' = 'Unspecified'
        '224.0.0.1' = 'Multicast'
        '240.0.0.1' = 'Reserved'
        '255.255.255.255' = 'Reserved'
        '100.64.0.1' = 'Public'
    }
    foreach ($ip in $kinds.Keys) {
        $actual = Get-IPv4Kind $ip
        if ($actual -ne $kinds[$ip]) {
            Add-SelfTestFailure "KIND $ip expected $($kinds[$ip]) got $actual"
        }
    }

    $prefixes = @{
        '255.255.255.0' = 24
        '255.255.0.0' = 16
        '255.0.0.0' = 8
        '255.255.255.128' = 25
        '255.255.255.252' = 30
        '255.254.0.0' = 15
        '255.255.0.255' = -1
        '255.255.255.254' = 31
        '255.255.255.255' = 32
        '0.0.0.0' = 0
        '255.255.255.1' = -1
        '256.0.0.0' = -1
    }
    foreach ($mask in $prefixes.Keys) {
        $actual = Get-MaskPrefixLength $mask
        if ($actual -ne $prefixes[$mask]) {
            Add-SelfTestFailure "PREFIX $mask expected $($prefixes[$mask]) got $actual"
        }
    }

    $accepted = @(
        (New-SelfTestCase '192.168.1.50' '255.255.255.0' '192.168.1.1' '192.168.1.1' '')
        (New-SelfTestCase '  192.168.10.20  ' ' 255.255.255.0 ' ' 192.168.10.1 ' ' 192.168.10.1 ' '')
        (New-SelfTestCase '10.1.2.3' '255.0.0.0' '10.0.0.1' '8.8.8.8' '')
        (New-SelfTestCase '10.1.2.3' '255.255.255.0' '10.1.2.1' '10.1.2.1' '')
        (New-SelfTestCase '10.255.255.254' '255.0.0.0' '10.0.0.1' '1.1.1.1' '')
        (New-SelfTestCase '172.16.5.10' '255.255.0.0' '172.16.0.1' '172.16.0.1' '')
        (New-SelfTestCase '172.31.1.20' '255.240.0.0' '172.16.0.1' '1.1.1.1' '')
        (New-SelfTestCase '192.168.1.50' '255.255.255.128' '192.168.1.1' '192.168.1.1' '')
        (New-SelfTestCase '192.168.1.129' '255.255.255.128' '192.168.1.130' '8.8.8.8' '')
        (New-SelfTestCase '192.168.001.050' '255.255.255.0' '192.168.1.1' '192.168.1.1' '')
    )
    foreach ($case in $accepted) { Assert-Accepted $case }

    $gw = '192.168.1.1'
    $mask = '255.255.255.0'
    $dns = '192.168.1.1'
    $rejected = @(
        (New-SelfTestCase '8.8.8.8' $mask $gw $dns '*公网*')
        (New-SelfTestCase '1.2.3.4' $mask '1.2.3.1' $dns '*公网*')
        (New-SelfTestCase '11.0.0.5' '255.0.0.0' '11.0.0.1' $dns '*公网*')
        (New-SelfTestCase '172.15.1.1' '255.255.0.0' '172.15.0.1' $dns '*公网*')
        (New-SelfTestCase '172.32.1.1' '255.255.0.0' '172.32.0.1' $dns '*公网*')
        (New-SelfTestCase '192.167.1.1' $mask '192.167.1.254' $dns '*公网*')
        (New-SelfTestCase '192.169.1.1' $mask '192.169.1.254' $dns '*公网*')
        (New-SelfTestCase '100.64.1.5' $mask '100.64.1.1' $dns '*公网*')
        (New-SelfTestCase '169.254.10.20' '255.255.0.0' '169.254.1.1' '169.254.1.1' '*链路本地*')
        (New-SelfTestCase '127.0.0.1' $mask $gw $dns '*公网*')
        (New-SelfTestCase '0.0.0.0' $mask $gw $dns '*公网*')
        (New-SelfTestCase '224.0.0.1' $mask $gw $dns '*公网*')
        (New-SelfTestCase '' $mask $gw $dns '*不是有效的 IPv4*')
        (New-SelfTestCase '192.168.1' $mask $gw $dns '*不是有效的 IPv4*')
        (New-SelfTestCase '192.168.1.50/24' $mask $gw $dns '*不是有效的 IPv4*')
        (New-SelfTestCase '192.168.1.0' $mask $gw $dns '*网段地址或广播地址*')
        (New-SelfTestCase '192.168.1.255' $mask $gw $dns '*网段地址或广播地址*')
        (New-SelfTestCase '10.0.0.0' '255.0.0.0' '10.0.0.1' $dns '*网段地址或广播地址*')
        (New-SelfTestCase '10.255.255.255' '255.0.0.0' '10.0.0.1' $dns '*网段地址或广播地址*')
        (New-SelfTestCase '192.168.1.127' '255.255.255.128' '192.168.1.1' $dns '*网段地址或广播地址*')
        (New-SelfTestCase '192.168.1.128' '255.255.255.128' '192.168.1.200' $dns '*网段地址或广播地址*')
        (New-SelfTestCase '192.168.1.50' '255.255.0.255' $gw $dns '*子网掩码*')
        (New-SelfTestCase '192.168.1.50' '255.255.255.254' $gw $dns '*子网掩码*')
        (New-SelfTestCase '192.168.1.50' '255.255.255.255' $gw $dns '*子网掩码*')
        (New-SelfTestCase '192.168.1.50' '254.0.0.0' '192.0.0.1' $dns '*子网掩码*')
        (New-SelfTestCase '192.168.1.50' '24' $gw $dns '*子网掩码*')
        (New-SelfTestCase '192.168.1.50' $mask '192.168.1.50' $dns '*不能与内网 IP 相同*')
        (New-SelfTestCase '192.168.1.50' $mask '192.168.2.1' $dns '*同一子网*')
        (New-SelfTestCase '192.168.1.50' '255.255.255.128' '192.168.1.200' $dns '*同一子网*')
        (New-SelfTestCase '192.168.1.50' $mask '8.8.8.8' $dns '*私有地址*')
        (New-SelfTestCase '192.168.1.50' $mask '169.254.1.1' $dns '*链路本地*')
        (New-SelfTestCase '192.168.1.50' $mask '192.168.1.255' $dns '*网段地址或广播地址*')
        (New-SelfTestCase '192.168.1.50' $mask '192.168.1.0' $dns '*网段地址或广播地址*')
        (New-SelfTestCase '192.168.1.50' $mask $gw '' '*DNS*')
        (New-SelfTestCase '192.168.1.50' $mask $gw '169.254.1.1' '*DNS*')
        (New-SelfTestCase '192.168.1.50' $mask $gw '127.0.0.1' '*DNS*')
        (New-SelfTestCase '192.168.1.50' $mask $gw '0.0.0.0' '*DNS*')
        (New-SelfTestCase '192.168.1.50' $mask $gw '224.0.0.1' '*DNS*')
        (New-SelfTestCase '192.168.1.50' $mask $gw '255.255.255.255' '*DNS*')
    )
    foreach ($case in $rejected) { Assert-Rejected $case }

    $canonical = ConvertTo-CanonicalIPv4 '192.168.001.050'
    if ($canonical -ne '192.168.1.50') {
        Add-SelfTestFailure "CANONICAL expected 192.168.1.50 got $canonical"
    }

    if ($script:SelfTestFailures.Count -gt 0) {
        foreach ($item in $script:SelfTestFailures) { Write-Host $item }
        return 1
    }
    Write-Host 'self-test passed'
    return 0
}

if ($SelfTest) {
    try {
        $code = Invoke-SelfTest
    } catch {
        Write-Host "$_"
        Write-Host $_.ScriptStackTrace
        exit 1
    }
    exit $code
}

try {
    if (Start-StaRelaunch) { exit 0 }
    Start-Switcher
    exit 0
} catch {
    try {
        Add-Type -AssemblyName System.Windows.Forms
        [void][System.Windows.Forms.MessageBox]::Show("$_", '局域网 IP 切换')
    } catch {
        Write-Error $_
    }
    exit 1
}
