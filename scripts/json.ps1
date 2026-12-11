# Case-sensitive JSON reading (Windows PowerShell 5.1 and PowerShell 7).
# ~/.claude.json can hold keys that differ only in case (e.g. "c:/repo/x" and "C:/repo/x");
# ConvertFrom-Json in PowerShell 5.1 rejects such files as "duplicate keys".
# Returns nested dictionaries (IDictionary) and lists; read only, never used to write files.
function ConvertFrom-JsonCaseSensitive {
    param([string]$Text)
    if ($PSVersionTable.PSVersion.Major -ge 7) {
        return ($Text | ConvertFrom-Json -AsHashtable -Depth 100)
    }
    Add-Type -AssemblyName System.Web.Extensions
    $js = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $js.MaxJsonLength = [int]::MaxValue
    $js.RecursionLimit = 1000
    return $js.DeserializeObject($Text)
}

# Throws if $Text is not valid JSON (case-sensitive keys allowed)
function Assert-ValidJson {
    param([string]$Text)
    $null = ConvertFrom-JsonCaseSensitive $Text
}

# Value of key $Name in a dictionary returned by ConvertFrom-JsonCaseSensitive, or $null
function Get-JsonValue {
    param($Dict, [string]$Name)
    if ($null -eq $Dict -or -not ($Dict -is [System.Collections.IDictionary])) { return $null }
    # Dictionary/Hashtable have ContainsKey; OrderedDictionary (PowerShell 7 -AsHashtable) only Contains
    $has = $false
    if ($Dict.PSObject.Methods['ContainsKey']) { $has = $Dict.ContainsKey($Name) } else { $has = ([System.Collections.IDictionary]$Dict).Contains($Name) }
    if ($has) { return $Dict[$Name] }
    return $null
}

# "command" of every iris-agentic-dev MCP entry in a Claude Code config (top level and per project)
function Get-IadMcpCommandsFromText {
    param([string]$Text)
    $cmds = @()
    $root = ConvertFrom-JsonCaseSensitive $Text
    $holders = @($root)
    $projects = Get-JsonValue $root 'projects'
    if ($projects -is [System.Collections.IDictionary]) { $holders += @($projects.Values) }
    foreach ($h in $holders) {
        $entry = Get-JsonValue (Get-JsonValue $h 'mcpServers') 'iris-agentic-dev'
        $cmd = Get-JsonValue $entry 'command'
        if ($cmd) { $cmds += [string]$cmd }
    }
    return $cmds
}
