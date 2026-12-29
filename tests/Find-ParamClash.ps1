<#
    Static check run by CI: finds an assignment inside a function to a
    variable that is also one of that function's typed parameters. PowerShell
    names are case-insensitive, so `$runIt = { ... }` in a function with a
    [switch]$RunIt parameter fails at run time (1.7.0 test build: the status
    window wouldn't open). Exits 1 if any are found.
#>
param([string[]]$Files = @(Get-ChildItem -LiteralPath (Split-Path -Parent $PSScriptRoot) -Filter *.ps1 | ForEach-Object { $_.FullName }))
$bad = 0
foreach ($f in $Files) {
    $ast = [System.Management.Automation.Language.Parser]::ParseFile((Resolve-Path $f), [ref]$null, [ref]$null)
    foreach ($fn in $ast.FindAll({ $args[0] -is [System.Management.Automation.Language.FunctionDefinitionAst] }, $true)) {
        $params = @()
        if ($fn.Parameters) { $params += $fn.Parameters }
        if ($fn.Body.ParamBlock) { $params += $fn.Body.ParamBlock.Parameters }
        $typed = @{}
        foreach ($p in $params) { if ($p.StaticType -ne [object]) { $typed[$p.Name.VariablePath.UserPath.ToLowerInvariant()] = $p.StaticType.Name } }
        if ($typed.Count -eq 0) { continue }
        foreach ($a in $fn.Body.FindAll({ $args[0] -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
            $l = $a.Left
            if ($l -is [System.Management.Automation.Language.VariableExpressionAst]) {
                $n = $l.VariablePath.UserPath.ToLowerInvariant()
                if ($typed.ContainsKey($n)) { "{0}:{1} {2} assigns to its [{3}] parameter `${4}" -f $f, $a.Extent.StartLineNumber, $fn.Name, $typed[$n], $l.VariablePath.UserPath; $bad++ }
            }
        }
    }
}
"parameter clashes: $bad"
if ($bad -gt 0) { exit 1 }
