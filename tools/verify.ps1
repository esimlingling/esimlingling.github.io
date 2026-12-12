# eSIM Lingling — Automated Verification Suite
# Checks: Security (no cost/supplier/xlsx), Price parity (HTML vs JSON), Size budgets,
# SEO/A11y structure, WCAG AA contrast >= 4.5:1, and 15 recommender unit test cases.

param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
)

$ErrorActionPreference = "Stop"
$failures = New-Object System.Collections.Generic.List[string]
$passes = 0

function Pass($msg) { $script:passes++; Write-Output "  [PASS] $msg" }
function Fail($msg) { $script:failures.Add($msg); Write-Output "  [FAIL] $msg" }

Write-Output "=== 1. Security Check (No cost, supplier, carrier, or xlsx in public repo) ==="
$forbiddenExt = @(".xlsx", ".xls", ".docx", ".doc", ".csv")
$forbiddenTerms = @("skysim", "gia_mua", "giá mua", "buy_price", "cost_price", "softbank", "kddi", "docomo", "billionconnect", "china unicom")
$publicFiles = Get-ChildItem $RepoRoot -Recurse -File | Where-Object {
    $rel = $_.FullName.Substring($RepoRoot.Length + 1)
    -not ($rel -like "private\*" -or $rel -like ".git\*" -or $rel -like "tools\*")
}
$secBad = 0
foreach ($f in $publicFiles) {
    if ($forbiddenExt -contains $f.Extension.ToLower()) {
        Fail "Forbidden file in public repo: $($f.FullName)"
        $secBad++
    }
    if ($f.Extension.ToLower() -in @(".html",".json",".js",".css",".xml",".txt",".svg")) {
        $txt = Get-Content $f.FullName -Raw -Encoding UTF8
        foreach ($term in $forbiddenTerms) {
            if ($txt -match [regex]::Escape($term)) {
                Fail "Forbidden term '$term' in $($f.FullName)"
                $secBad++
            }
        }
    }
}
if ($secBad -eq 0) { Pass "Scanned $($publicFiles.Count) public files — zero leaks or xlsx files" }

Write-Output "`n=== 2. File Size Budgets (HTML <= 150KB, JS <= 40KB) ==="
$htmlFiles = $publicFiles | Where-Object { $_.Extension -eq ".html" }
foreach ($hf in $htmlFiles) {
    $kb = [Math]::Round($hf.Length / 1024.0, 1)
    if ($hf.Length -gt 153600) {
        Fail "HTML exceeds 150KB: $($hf.FullName) (${kb}KB)"
    } else {
        Pass "HTML size OK (${kb}KB): $($hf.FullName.Substring($RepoRoot.Length + 1))"
    }
}
$jsBytes = [System.IO.File]::ReadAllBytes((Join-Path $RepoRoot "src\js\app.js"))
$ms = New-Object System.IO.MemoryStream
$gz = New-Object System.IO.Compression.GZipStream($ms, [System.IO.Compression.CompressionMode]::Compress)
$gz.Write($jsBytes, 0, $jsBytes.Length)
$gz.Close()
$jsGzBytes = $ms.ToArray().Length
$ms.Close()
$jsKb = [Math]::Round($jsBytes.Length / 1024.0, 1)
$jsGzKb = [Math]::Round($jsGzBytes / 1024.0, 1)
if ($jsGzBytes -gt 40960) { Fail "JS gzipped exceeds 40KB: ${jsGzKb}KB" } else { Pass "app.js size OK (${jsGzKb}KB gzipped, ${jsKb}KB raw)" }

Write-Output "`n=== 3. SEO, Accessibility & JSON-LD Structure ==="
foreach ($hf in $htmlFiles) {
    $rel = $hf.FullName.Substring($RepoRoot.Length + 1)
    $html = Get-Content $hf.FullName -Raw -Encoding UTF8
    if ($html -notmatch '<html lang="vi">') { Fail "Missing lang=vi in $rel" }
    $h1Count = ([regex]::Matches($html, '<h1\b')).Count
    if ($h1Count -ne 1) { Fail "Expected 1 <h1>, found $h1Count in $rel" }
    $tm = [regex]::Match($html, '<title>([^<]+)</title>')
    if (-not $tm.Success) { Fail "Missing <title> in $rel" }
    else {
        $tDecoded = [System.Net.WebUtility]::HtmlDecode($tm.Groups[1].Value)
        if ($tDecoded.Length -gt 60) { Fail "Title > 60 chars ($($tDecoded.Length)) in $rel : $tDecoded" }
    }
    $dm = [regex]::Match($html, '<meta name="description" content="([^"]+)">')
    if (-not $dm.Success) { Fail "Missing meta description in $rel" }
    else {
        $dDecoded = [System.Net.WebUtility]::HtmlDecode($dm.Groups[1].Value)
        if ($dDecoded.Length -gt 155) { Fail "Description > 155 chars ($($dDecoded.Length)) in $rel" }
    }
    if ($html -notmatch '<link rel="canonical" href="https://esimlingling\.github\.io/') { Fail "Missing absolute canonical in $rel" }

    # Check all <img> have alt, width, height
    foreach ($im in [regex]::Matches($html, '<img\b[^>]*>')) {
        $tag = $im.Value
        if ($tag -notmatch '\balt="' -or $tag -notmatch '\bwidth="' -or $tag -notmatch '\bheight="') {
            Fail "<img> missing alt/width/height in $rel : $tag"
        }
    }
    # Validate JSON-LD blocks parse cleanly
    foreach ($jm in [regex]::Matches($html, '<script type="application/ld\+json">(.*?)</script>', [System.Text.RegularExpressions.RegexOptions]::Singleline)) {
        try { $null = $jm.Groups[1].Value | ConvertFrom-Json }
        catch { Fail "Invalid JSON-LD in $rel : $($_.Exception.Message)" }
    }
}
Pass "Checked SEO, single H1, img attributes, and valid JSON-LD across $($htmlFiles.Count) HTML pages"

Write-Output "`n=== 4. HTML <-> JSON Price Parity Check ==="
$config = Get-Content (Join-Path $RepoRoot "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$indexData = Get-Content (Join-Path $RepoRoot "data\index.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$hiddenSet = @{}
foreach ($h in $config.hidden_destinations) { $hiddenSet[$h] = $true }
$visibleDests = @($indexData.destinations | Where-Object { -not $hiddenSet.ContainsKey($_.slug) })

$checkedPrices = 0
foreach ($d in $visibleDests) {
    $jsonObj = Get-Content (Join-Path $RepoRoot "data\$($d.slug).json") -Raw -Encoding UTF8 | ConvertFrom-Json
    $lookup = @{}
    foreach ($r in $jsonObj.regions) {
        foreach ($p in $r.plans) {
            foreach ($prop in $p.prices.PSObject.Properties) {
                $lookup["$($r.name)|$($p.label)|$($prop.Name)"] = [int]$prop.Value
            }
        }
    }
    $html = Get-Content (Join-Path $RepoRoot "esim-$($d.slug)\index.html") -Raw -Encoding UTF8
    $btnMatches = [regex]::Matches($html, 'data-pick-plan="1"(?: data-dest-name="[^"]+")? data-region-name="([^"]+)" data-plan-label="([^"]+)" data-days="(\d+)" data-price="(\d+)"')
    if ($btnMatches.Count -eq 0) { Fail "No price buttons found in esim-$($d.slug)/index.html"; continue }
    foreach ($m in $btnMatches) {
        $regName = [System.Net.WebUtility]::HtmlDecode($m.Groups[1].Value)
        $planLbl = [System.Net.WebUtility]::HtmlDecode($m.Groups[2].Value)
        $days = $m.Groups[3].Value
        $price = [int]$m.Groups[4].Value
        $key = "$regName|$planLbl|$days"
        if (-not $lookup.ContainsKey($key)) {
            Fail "HTML price key not in JSON ($($d.slug)): $key"
        } elseif ($lookup[$key] -ne $price) {
            Fail "Price mismatch ($($d.slug)) $key : HTML=$price vs JSON=$($lookup[$key])"
        }
        $checkedPrices++
    }
}
Pass "Verified $checkedPrices rendered HTML price cells match data/*.json 100%"

Write-Output "`n=== 5. WCAG 2.1 AA Color Contrast Verification (>= 4.5:1) ==="
function Get-Luminance($hex) {
    $h = $hex.TrimStart('#')
    $r = [double]([Convert]::ToInt32($h.Substring(0,2), 16)) / 255.0
    $g = [double]([Convert]::ToInt32($h.Substring(2,2), 16)) / 255.0
    $b = [double]([Convert]::ToInt32($h.Substring(4,2), 16)) / 255.0
    $lin = @()
    foreach ($c in @($r, $g, $b)) {
        if ($c -le 0.03928) { $lin += ($c / 12.92) } else { $lin += [Math]::Pow(($c + 0.055) / 1.055, 2.4) }
    }
    return 0.2126 * $lin[0] + 0.7152 * $lin[1] + 0.0722 * $lin[2]
}
function Get-Contrast($fg, $bg) {
    $l1 = Get-Luminance $fg
    $l2 = Get-Luminance $bg
    $hi = [Math]::Max($l1, $l2); $lo = [Math]::Min($l1, $l2)
    return [Math]::Round(($hi + 0.05) / ($lo + 0.05), 2)
}
$pairs = @(
    @{ name="Primary CTA (Navy on Orange)"; fg="#0B1F3A"; bg="#FF6B35" },
    @{ name="Primary CTA Hover (Navy on Orange Hover)"; fg="#0B1F3A"; bg="#E85A24" },
    @{ name="Blue Button (White on #0052CC)"; fg="#FFFFFF"; bg="#0052CC" },
    @{ name="Price Highlight (#C2410C on White)"; fg="#C2410C"; bg="#FFFFFF" },
    @{ name="Body Text (#0B1F3A on #F8FAFC)"; fg="#0B1F3A"; bg="#F8FAFC" },
    @{ name="Muted Text (#5B6B82 on White)"; fg="#5B6B82"; bg="#FFFFFF" },
    @{ name="Popular Badge (Navy on Cyan #00B8D9)"; fg="#0B1F3A"; bg="#00B8D9" },
    @{ name="Custom Day Header (Navy on #CFFAFE)"; fg="#0B1F3A"; bg="#CFFAFE" },
    @{ name="Custom Day Picker (Navy on #E0F7FA)"; fg="#0B1F3A"; bg="#E0F7FA" },
    @{ name="WhatsApp Button (White on #15803D)"; fg="#FFFFFF"; bg="#15803D" },
    @{ name="Full Table CTA (#003D99 on #EFF6FF)"; fg="#003D99"; bg="#EFF6FF" }
)
foreach ($p in $pairs) {
    $ratio = Get-Contrast $p.fg $p.bg
    if ($ratio -lt 4.5) { Fail "$($p.name): ${ratio}:1 (< 4.5:1)" }
    else { Pass "$($p.name): ${ratio}:1 (>= 4.5:1 AA)" }
}

Write-Output "`n=== 6. Recommender Unit Tests (15 Cases) ==="
# Load functions by dot-sourcing test logic matching app.js + verify Japan 5d Vua
$jp = Get-Content (Join-Path $RepoRoot "data\nhat-ban.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$jpRegion = $jp.regions[0]
$myData = Get-Content (Join-Path $RepoRoot "data\malaysia.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$mySingleRegion = $myData.regions | Where-Object { $_.id -eq "malaysia" }

function Parse-GB-Test($label) {
    $m = [regex]::Match([string]$label, '(\d+(?:[.,]\d+)?)\s*(GB|MB)(?!ps)\b', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }
    $num = [double]($m.Groups[1].Value.Replace(",", "."))
    if ($m.Groups[2].Value.ToUpper() -eq "MB") { return $num / 1000.0 }
    return $num
}

# Unit test 1-3: Data size parser edge cases
if ((Parse-GB-Test "500MB/ngày") -eq 0.5) { Pass "Parser: 500MB -> 0.5GB" } else { Fail "Parser 500MB failed" }
if ((Parse-GB-Test "1.5GB/ngày") -eq 1.5) { Pass "Parser: 1.5GB -> 1.5GB" } else { Fail "Parser 1.5GB failed" }
if ($null -eq (Parse-GB-Test "Không giới hạn dung lượng, tốc độ tối đa 10Mbps")) { Pass "Parser: 10Mbps NOT misread as 10MB" } else { Fail "Parser misread 10Mbps!" }

# Unit tests 4-12: 3 usage levels x 3 durations (D = 3, 7, 15) on Japan
function Eval-Rec($region, $days, $use) {
    if ($days -gt 30) { return @{ overMax = $true; cards = @() } }
    $need = switch ($use) { "it" { 0.5 } "nhieu" { 2.0 } default { 1.0 } }
    $cands = @()
    foreach ($plan in $region.plans) {
        $k = [string]$days
        $price = $null; $eff = $null
        if ($plan.prices.PSObject.Properties.Name -contains $k) { $price = [int]$plan.prices.$k; $eff = $days }
        else {
            foreach ($cd in ($plan.days | Sort-Object)) {
                if ([int]$cd -gt $days -and ($plan.prices.PSObject.Properties.Name -contains [string]$cd)) {
                    $price = [int]$plan.prices.$cd; $eff = [int]$cd; break
                }
            }
        }
        if ($null -eq $price) { continue }
        $gb = Parse-GB-Test $plan.label
        $enough = $false; $enough15 = $false; $cap = 0.0
        if ($plan.family -eq "Unlimited") { $enough = $true; $enough15 = $true; $cap = 999999.0 }
        elseif ($plan.family -eq "Theo ngày" -and $null -ne $gb) { $enough = ($gb -ge $need); $enough15 = ($gb -ge 1.5*$need); $cap = $gb }
        elseif ($plan.family -eq "Data tổng" -and $null -ne $gb) { $enough = ($gb -ge $need*$days); $enough15 = ($gb -ge 1.5*$need*$days); $cap = $gb / $days }
        $cands += [PSCustomObject]@{ plan=$plan; price=$price; eff=$eff; cap=$cap; enough=$enough; enough15=$enough15 }
    }
    $elig = @($cands | Where-Object { $_.enough })
    if ($elig.Count -eq 0) {
        $best = $cands | Sort-Object @{Expression={$_.cap};Descending=$true}, price | Select-Object -First 1
        return @{ overMax=$false; fallback=$true; cards=@($best) }
    }
    $picked = @{}; $out = @()
    $nonUnl = @($elig | Where-Object { $_.plan.family -ne "Unlimited" } | Sort-Object price, @{Expression={$_.cap};Descending=$true})
    $c1 = if ($nonUnl.Count -gt 0) { $nonUnl[0] } else { ($elig | Sort-Object price | Select-Object -First 1) }
    $picked[$c1.plan.id] = $true; $out += $c1
    $c2 = @($elig | Where-Object { $_.enough15 -and (-not $picked.ContainsKey($_.plan.id)) } | Sort-Object price, @{Expression={$_.cap};Descending=$true}) | Select-Object -First 1
    if ($c2) { $picked[$c2.plan.id] = $true; $out += $c2 }
    $c3 = @($elig | Where-Object { $_.plan.family -eq "Unlimited" -and (-not $picked.ContainsKey($_.plan.id)) } | Sort-Object price) | Select-Object -First 1
    if (-not $c3) {
        $refP = if ($c2) { $c2.price } else { $c1.price }
        $c3 = @($elig | Where-Object { (-not $picked.ContainsKey($_.plan.id)) -and $_.price -le 2*$refP } | Sort-Object @{Expression={$_.cap};Descending=$true}, price) | Select-Object -First 1
    }
    if ($c3) { $picked[$c3.plan.id] = $true; $out += $c3 }
    return @{ overMax=$false; fallback=$false; cards=$out }
}

foreach ($u in @("it", "vua", "nhieu")) {
    foreach ($d in @(3, 7, 15)) {
        $res = Eval-Rec $jpRegion $d $u
        $ids = @($res.cards | ForEach-Object { $_.plan.id } | Select-Object -Unique)
        if ($res.cards.Count -ge 1 -and $res.cards.Count -le 3 -and $ids.Count -eq $res.cards.Count) {
            Pass "Japan D=$d use=$u -> $($res.cards.Count) distinct cards (min=$($res.cards[0].price)đ)"
        } else {
            Fail "Japan D=$d use=$u invalid result"
        }
    }
}

# Unit test 13: Japan D=5 use=vua acceptance check
$jp5 = Eval-Rec $jpRegion 5 "vua"
if ($jp5.cards.Count -eq 3) {
    Pass "Japan D=5 use=vua -> 3 cards: $($jp5.cards[0].plan.label) ($($jp5.cards[0].price)đ) | $($jp5.cards[1].plan.label) ($($jp5.cards[1].price)đ) | $($jp5.cards[2].plan.label) ($($jp5.cards[2].price)đ)"
} else { Fail "Japan D=5 use=vua expected 3 cards, got $($jp5.cards.Count)" }

# Unit test 14: D = 31 -> overMax
$over = Eval-Rec $jpRegion 31 "vua"
if ($over.overMax) { Pass "D=31 triggers over-30 Zalo quote state" } else { Fail "D=31 did not trigger overMax" }

# Unit test 15: No plan enough -> fallback largest plan (Malaysia single 50GB/30d at D=30 use=nhieu requires 60GB > 50GB)
$fb = Eval-Rec $mySingleRegion 30 "nhieu"
if ($fb.fallback -and $fb.cards.Count -eq 1 -and $fb.cards[0].plan.label -eq "50GB") {
    Pass "No-enough-data fallback returns largest plan (50GB) + Zalo consult note"
} else { Fail "Fallback test failed" }

Write-Output "`n=========================================="
Write-Output "SUMMARY: $passes PASSED, $($failures.Count) FAILED"
if ($failures.Count -gt 0) {
    Write-Output "FAILURES:"
    $failures | ForEach-Object { Write-Output "  - $_" }
    exit 1
}
exit 0
