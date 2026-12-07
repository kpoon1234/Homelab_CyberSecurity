#Requires -Version 5.1
#Requires -Modules ActiveDirectory
#Requires -RunAsAdministrator
<#
.SYNOPSIS
    Creates the lab OUs, department groups and users in Active Directory from a CSV file.

.DESCRIPTION
    1. Creates OUs at the domain root: IT, HR, Finance, Workstations, Servers.
    2. Creates one global security group per department: IT-Staff, HR-Staff, Finance-Staff.
    3. Creates one user per CSV row in the OU of the user's department,
       then adds the user to the department group.

    The script asks for ONE initial password at run time. Every new user must
    change it at first logon. No password is stored in the CSV or in this script.

    Safe to run more than once: OUs, groups and users that already exist are skipped.

.PARAMETER CsvPath
    CSV file with the columns FirstName, LastName, Department, Title.
    Default: users-sample.csv in the same folder as this script.

.EXAMPLE
    .\create-users.ps1

.EXAMPLE
    .\create-users.ps1 -CsvPath C:\Lab\scripts\users-sample.csv
#>
[CmdletBinding()]
param(
    [string]$CsvPath = (Join-Path $PSScriptRoot 'users-sample.csv')
)

$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$Departments = @('IT', 'HR', 'Finance')
$OtherOUs    = @('Workstations', 'Servers')

$domain   = Get-ADDomain
$domainDN = $domain.DistinguishedName   # DC=homelab,DC=local
$dnsRoot  = $domain.DNSRoot             # homelab.local

# Username rule: first.last, lower case, letters/digits/dot only, max 20 characters
function Get-SamAccountName {
    param([string]$First, [string]$Last)
    $sam = ('{0}.{1}' -f $First, $Last).ToLower() -replace '[^a-z0-9.]', ''
    if ($sam.Length -gt 20) { $sam = $sam.Substring(0, 20) }
    return $sam
}

# ---------------------------------------------------------------------------
# Step 1: read and check the CSV before changing anything in AD
# ---------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $CsvPath)) { throw "CSV file not found: $CsvPath" }
$rows = @(Import-Csv -LiteralPath $CsvPath)
if ($rows.Count -eq 0) { throw "CSV file has no users: $CsvPath" }

$required = 'FirstName', 'LastName', 'Department', 'Title'
$columns  = $rows[0].PSObject.Properties.Name
$missing  = $required | Where-Object { $_ -notin $columns }
if ($missing) { throw "CSV is missing column(s): $($missing -join ', ')" }

$users  = @()
$lineNo = 1   # line 1 is the header
foreach ($row in $rows) {
    $lineNo++
    $u = [pscustomobject]@{
        FirstName  = "$($row.FirstName)".Trim()
        LastName   = "$($row.LastName)".Trim()
        Department = "$($row.Department)".Trim()
        Title      = "$($row.Title)".Trim()
        Sam        = $null
    }
    if (-not $u.FirstName -or -not $u.LastName) {
        throw "Line ${lineNo}: FirstName and LastName are required."
    }
    if ($u.Department -notin $Departments) {
        throw "Line ${lineNo}: unknown department '$($u.Department)'. Use one of: $($Departments -join ', ')"
    }
    $u.Sam = Get-SamAccountName $u.FirstName $u.LastName
    $users += $u
}

$dupes = $users | Group-Object Sam | Where-Object Count -gt 1
if ($dupes) { throw "Duplicate usernames in CSV: $($dupes.Name -join ', ')" }

Write-Host "CSV OK: $($users.Count) users found in $CsvPath"

# ---------------------------------------------------------------------------
# Step 2: ask for the initial password and check it against the domain policy
# ---------------------------------------------------------------------------
$password = Read-Host -AsSecureString -Prompt 'Initial password for all new users (they must change it at first logon)'
$confirm  = Read-Host -AsSecureString -Prompt 'Type the same password again'

$plain        = [System.Net.NetworkCredential]::new('', $password).Password
$plainConfirm = [System.Net.NetworkCredential]::new('', $confirm).Password
$policy       = Get-ADDefaultDomainPasswordPolicy

$problem = $null
if ($plain -cne $plainConfirm) {
    $problem = 'The two passwords do not match.'
}
elseif ($plain.Length -lt $policy.MinPasswordLength) {
    $problem = "The password must be at least $($policy.MinPasswordLength) characters."
}
elseif ($policy.ComplexityEnabled) {
    $classes = 0
    if ($plain -cmatch '[A-Z]')        { $classes++ }
    if ($plain -cmatch '[a-z]')        { $classes++ }
    if ($plain -match  '[0-9]')        { $classes++ }
    if ($plain -match  '[^a-zA-Z0-9]') { $classes++ }
    if ($classes -lt 3) {
        $problem = 'The password needs 3 of these 4: upper case, lower case, digit, symbol.'
    }
}
Remove-Variable plain, plainConfirm, confirm
if ($problem) { throw $problem }

# ---------------------------------------------------------------------------
# Step 3: OUs
# ---------------------------------------------------------------------------
Write-Host "`nOrganizational units"
foreach ($ou in ($Departments + $OtherOUs)) {
    $ouDN = "OU=$ou,$domainDN"
    if (Get-ADOrganizationalUnit -Filter "DistinguishedName -eq '$ouDN'") {
        Write-Host "  skip    $ou (already exists)"
    }
    else {
        New-ADOrganizationalUnit -Name $ou -Path $domainDN -ProtectedFromAccidentalDeletion $true
        Write-Host "  create  $ou"
    }
}

# ---------------------------------------------------------------------------
# Step 4: one security group per department, stored in the department OU
# ---------------------------------------------------------------------------
Write-Host "`nGroups"
foreach ($dept in $Departments) {
    $groupName = "$dept-Staff"
    if (Get-ADGroup -Filter "SamAccountName -eq '$groupName'") {
        Write-Host "  skip    $groupName (already exists)"
    }
    else {
        New-ADGroup -Name $groupName -SamAccountName $groupName `
            -GroupScope Global -GroupCategory Security `
            -Path "OU=$dept,$domainDN" -Description "All $dept department staff"
        Write-Host "  create  $groupName"
    }
}

# ---------------------------------------------------------------------------
# Step 5: users
# ---------------------------------------------------------------------------
Write-Host "`nUsers"
$created = 0
$skipped = 0
foreach ($u in $users) {
    if (Get-ADUser -Filter "SamAccountName -eq '$($u.Sam)'") {
        Write-Host "  skip    $($u.Sam) (already exists)"
        $skipped++
        continue
    }

    $newUser = @{
        Name                  = "$($u.FirstName) $($u.LastName)"
        GivenName             = $u.FirstName
        Surname               = $u.LastName
        DisplayName           = "$($u.FirstName) $($u.LastName)"
        SamAccountName        = $u.Sam
        UserPrincipalName     = "$($u.Sam)@$dnsRoot"
        Department            = $u.Department
        Title                 = $u.Title
        Path                  = "OU=$($u.Department),$domainDN"
        AccountPassword       = $password
        ChangePasswordAtLogon = $true
        Enabled               = $true
    }

    try {
        New-ADUser @newUser
        Add-ADGroupMember -Identity "$($u.Department)-Staff" -Members $u.Sam
    }
    catch {
        # New-ADUser can leave a disabled half-created account when setting the
        # password fails. Remove it so the next run can create it cleanly.
        $partial = Get-ADUser -Filter "SamAccountName -eq '$($u.Sam)'"
        if ($partial) { Remove-ADUser -Identity $partial -Confirm:$false }
        throw "Could not create $($u.Sam): $($_.Exception.Message)"
    }

    Write-Host ("  create  {0,-22} {1,-8} {2}" -f $u.Sam, $u.Department, $u.Title)
    $created++
}

Write-Host "`nDone. Users created: $created, skipped: $skipped"
Write-Host 'Every new user must change the initial password at first logon.'
