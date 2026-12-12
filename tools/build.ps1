# eSIM Lingling — Static Site Builder (Windows PowerShell 5.1+ / 7+)
# Zero external dependencies. Reads config.json, data/*.json, src/content/destinations_content.json.
# Fails immediately if forbidden fields/strings or invalid prices are detected.

param(
    [string]$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
)

$ErrorActionPreference = "Stop"
$Utf8NoBom = New-Object System.Text.UTF8Encoding($false)

function Write-Utf8($path, $content) {
    $dir = Split-Path $path -Parent
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    [System.IO.File]::WriteAllText($path, $content, $Utf8NoBom)
}

function Html-Escape($text) {
    if ($null -eq $text) { return "" }
    $s = [string]$text
    $s = $s.Replace("&", "&amp;").Replace("<", "&lt;").Replace(">", "&gt;").Replace('"', "&quot;").Replace("'", "&#39;")
    return $s
}

function Format-VND($n) {
    return ([int][Math]::Round([double]$n)).ToString("N0", [System.Globalization.CultureInfo]::GetCultureInfo("vi-VN")) + "đ"
}

function Parse-DataGB($label) {
    $m = [regex]::Match([string]$label, '(\d+(?:[.,]\d+)?)\s*(GB|MB)(?!ps)\b', [System.Text.RegularExpressions.RegexOptions]::IgnoreCase)
    if (-not $m.Success) { return $null }
    $num = [double]($m.Groups[1].Value.Replace(",", "."))
    if ($m.Groups[2].Value.ToUpper() -eq "MB") { return $num / 1000.0 }
    return $num
}

function Get-PlanPriceForDays($plan, $days) {
    $d = [int]$days
    $k = [string]$d
    if ($plan.prices.PSObject.Properties.Name -contains $k) {
        return @{ price = [int]$plan.prices.$k; effectiveDays = $d }
    }
    $sorted = @($plan.days | Sort-Object)
    foreach ($cand in $sorted) {
        if ([int]$cand -gt $d) {
            $ck = [string]$cand
            if ($plan.prices.PSObject.Properties.Name -contains $ck) {
                return @{ price = [int]$plan.prices.$ck; effectiveDays = [int]$cand }
            }
        }
    }
    return $null
}

function Get-RecommendCards($region, $days, $useLevel) {
    $need = switch ($useLevel) { "it" { 0.5 } "nhieu" { 2.0 } default { 1.0 } }
    $cands = @()
    foreach ($plan in $region.plans) {
        $pr = Get-PlanPriceForDays $plan $days
        if ($null -eq $pr) { continue }
        $gb = Parse-DataGB $plan.label
        $enough = $false
        $enough15 = $false
        $dailyCap = 0.0
        if ($plan.family -eq "Unlimited") {
            $enough = $true; $enough15 = $true
            $dailyCap = if ($null -ne $gb) { [Math]::Max($gb, 100.0) } else { 999999.0 }
        } elseif ($plan.family -eq "Theo ngày" -and $null -ne $gb) {
            $enough = ($gb -ge $need); $enough15 = ($gb -ge (1.5 * $need)); $dailyCap = $gb
        } elseif ($plan.family -eq "Data tổng" -and $null -ne $gb) {
            $enough = ($gb -ge ($need * $days)); $enough15 = ($gb -ge (1.5 * $need * $days)); $dailyCap = $gb / [Math]::Max(1, $days)
        }
        $cands += [PSCustomObject]@{
            plan = $plan; price = [int]$pr.price; effectiveDays = [int]$pr.effectiveDays
            pricePerDay = [int][Math]::Round($pr.price / $days); dailyCap = $dailyCap
            enough = $enough; enough15 = $enough15
        }
    }
    $eligible = @($cands | Where-Object { $_.enough })
    if ($eligible.Count -eq 0) {
        $best = $cands | Sort-Object @{Expression={$_.dailyCap}; Descending=$true}, @{Expression={$_.price}; Ascending=$true} | Select-Object -First 1
        if ($null -eq $best) { return @() }
        return @([PSCustomObject]@{ tier="Gợi ý lớn nhất"; tierKey="fallback"; item=$best })
    }
    $picked = @{}
    $cards = @()
    $nonUnl = @($eligible | Where-Object { $_.plan.family -ne "Unlimited" } | Sort-Object price, @{Expression={$_.dailyCap}; Descending=$true})
    $c1 = if ($nonUnl.Count -gt 0) { $nonUnl[0] } else { ($eligible | Sort-Object price | Select-Object -First 1) }
    if ($c1) { $picked[$c1.plan.id] = $true; $cards += [PSCustomObject]@{ tier="Tiết kiệm"; tierKey="tiet-kiem"; item=$c1 } }

    $c2Pool = @($eligible | Where-Object { $_.enough15 -and (-not $picked.ContainsKey($_.plan.id)) } | Sort-Object price, @{Expression={$_.dailyCap}; Descending=$true})
    $c2 = if ($c2Pool.Count -gt 0) { $c2Pool[0] } else { $null }
    if ($c2) { $picked[$c2.plan.id] = $true; $cards += [PSCustomObject]@{ tier="Phổ biến"; tierKey="pho-bien"; item=$c2 } }

    $unlPool = @($eligible | Where-Object { $_.plan.family -eq "Unlimited" -and (-not $picked.ContainsKey($_.plan.id)) } | Sort-Object price)
    $c3 = if ($unlPool.Count -gt 0) { $unlPool[0] } else { $null }
    if ($null -eq $c3) {
        $refPrice = if ($c2) { $c2.price } elseif ($c1) { $c1.price } else { 999999999 }
        $altPool = @($eligible | Where-Object { (-not $picked.ContainsKey($_.plan.id)) -and ($_.price -le (2 * $refPrice)) } | Sort-Object @{Expression={$_.dailyCap}; Descending=$true}, price)
        $c3 = if ($altPool.Count -gt 0) { $altPool[0] } else { $null }
    }
    if ($c3) { $picked[$c3.plan.id] = $true; $cards += [PSCustomObject]@{ tier="Thoải mái"; tierKey="thoai-mai"; item=$c3 } }
    return $cards
}

# 1. Load Config & Validate JSON Data
$config = Get-Content (Join-Path $RepoRoot "config.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$indexData = Get-Content (Join-Path $RepoRoot "data\index.json") -Raw -Encoding UTF8 | ConvertFrom-Json
$contentMap = Get-Content (Join-Path $RepoRoot "src\content\destinations_content.json") -Raw -Encoding UTF8 | ConvertFrom-Json

$forbiddenTerms = @("skysim", "gia_mua", "giá mua", "buy_price", "cost_price", "softbank", "kddi", "docomo", "billionconnect", "china unicom")
Get-ChildItem (Join-Path $RepoRoot "data\*.json") | ForEach-Object {
    $raw = Get-Content $_.FullName -Raw -Encoding UTF8
    foreach ($term in $forbiddenTerms) {
        if ($raw -match [regex]::Escape($term)) {
            throw "SECURITY STOP: Forbidden term '$term' detected in $($_.Name)"
        }
    }
}

$hiddenSet = @{}
foreach ($h in $config.hidden_destinations) { $hiddenSet[$h] = $true }
$visibleDests = @($indexData.destinations | Where-Object { -not $hiddenSet.ContainsKey($_.slug) })

if ($visibleDests.Count -eq 0) { throw "No visible destinations found!" }

# Load and validate each visible destination JSON
$destObjects = @{}
foreach ($d in $visibleDests) {
    $jsonPath = Join-Path $RepoRoot ("data\" + $d.slug + ".json")
    if (-not (Test-Path $jsonPath)) { throw "Missing data file: $jsonPath" }
    $obj = Get-Content $jsonPath -Raw -Encoding UTF8 | ConvertFrom-Json
    $planTotal = 0
    foreach ($r in $obj.regions) {
        foreach ($p in $r.plans) {
            $planTotal++
            foreach ($prop in $p.prices.PSObject.Properties) {
                $val = [int]$prop.Value
                if ($val -le 0) { throw "Invalid non-positive price in $($d.slug) plan $($p.id)" }
            }
        }
    }
    if ($planTotal -eq 0) { throw "Destination $($d.slug) has zero plans!" }
    $destObjects[$d.slug] = $obj
}

# Clean up HTML dirs for hidden destinations so stale pages are never published
foreach ($h in $config.hidden_destinations) {
    $staleDir = Join-Path $RepoRoot ("esim-" + $h)
    if (Test-Path $staleDir) { Remove-Item $staleDir -Recurse -Force }
}

# Inline square brand icons (Zalo & WhatsApp)
$zaloIconSvg = '<svg class="btn-icon-svg" viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><rect x="1" y="1" width="22" height="22" rx="6" fill="#0068FF"/><text x="12" y="15.3" text-anchor="middle" font-family="system-ui,Arial,sans-serif" font-size="8.6" font-weight="800" fill="#FFFFFF">Zalo</text></svg>'
$waIconSvg = '<svg class="btn-icon-svg" viewBox="0 0 24 24" width="20" height="20" aria-hidden="true"><rect x="1" y="1" width="22" height="22" rx="6" fill="#15803D"/><path fill="#FFFFFF" d="M12.03 5.2c-3.71 0-6.73 3.02-6.73 6.73 0 1.19.31 2.34.9 3.36l-.95 3.49 3.57-.94c.98.54 2.09.82 3.21.82 3.71 0 6.73-3.02 6.73-6.73S15.74 5.2 12.03 5.2zm3.93 9.52c-.16.46-.96.88-1.32.94-.34.05-.77.07-1.24-.08-.29-.09-.65-.21-1.12-.41-1.97-.85-3.26-2.84-3.36-2.98-.1-.14-.8-1.07-.8-2.04 0-.97.51-1.45.69-1.64.18-.2.39-.25.53-.25h.38c.12 0 .28-.05.45.34.16.39.56 1.37.61 1.47.05.1.08.22.01.35-.07.14-.1.22-.2.33-.1.12-.21.26-.3.35-.1.1-.2.21-.09.41.12.2.52.85 1.11 1.38.76.68 1.41.89 1.6.99.2.1.31.08.43-.05.12-.14.5-.58.63-.77.14-.2.27-.16.45-.1.18.07 1.15.54 1.35.64.2.1.33.15.38.23.05.08.05.48-.11.94z"/></svg>'

function Render-ContactPill($extraClass) {
    $cls = if ($extraClass) { "contact-pill $extraClass" } else { "contact-pill" }
    return @"
<div class="$cls" aria-label="Liên hệ Zalo hoặc WhatsApp $($config.zalo_display)">
  <a class="contact-sq contact-sq--zalo" href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank" title="Chat Zalo $($config.zalo_display)" aria-label="Chat Zalo $($config.zalo_display)">$zaloIconSvg</a>
  <a class="contact-sq contact-sq--wa" href="$($config.whatsapp_url)" data-wa-consult="1" rel="noopener noreferrer" target="_blank" title="Chat WhatsApp $($config.zalo_display)" aria-label="Chat WhatsApp $($config.zalo_display)">$waIconSvg</a>
  <a class="contact-phone-num" href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank">$($config.zalo_display)</a>
</div>
"@
}

# Shared HTML Components
function Render-Header($rel, $activeNav) {
    $aDest = if ($activeNav -eq "dest") { ' aria-current="page"' } else { '' }
    $aGuide = if ($activeNav -eq "guide") { ' aria-current="page"' } else { '' }
    $aFaq = if ($activeNav -eq "faq") { ' aria-current="page"' } else { '' }
    return @"
<a class="skip-link" href="#main-content">Chuyển tới nội dung chính</a>
<header class="site-header">
  <div class="container header-inner">
    <a class="brand-link" href="${rel}" aria-label="eSIM Lingling – Trang chủ">
      <img src="${rel}assets/img/logo-horizontal.png" alt="eSIM Lingling" width="175" height="40">
    </a>
    <nav class="nav-desktop" aria-label="Điều hướng chính">
      <a class="nav-link"$aDest href="${rel}#diem-den">Điểm đến</a>
      <a class="nav-link"$aGuide href="${rel}huong-dan-cai-dat-esim/">Hướng dẫn</a>
      <a class="nav-link"$aFaq href="${rel}hoi-dap/">Hỏi đáp</a>
    </nav>
    <div class="header-actions">
      $(Render-ContactPill "")
      <button type="button" class="menu-toggle" id="menu-toggle" aria-expanded="false" aria-controls="nav-mobile" aria-label="Mở menu">
        <svg width="22" height="22" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2" aria-hidden="true"><line x1="3" y1="6" x2="21" y2="6"/><line x1="3" y1="12" x2="21" y2="12"/><line x1="3" y1="18" x2="21" y2="18"/></svg>
      </button>
    </div>
  </div>
  <nav class="nav-mobile" id="nav-mobile" aria-label="Điều hướng di động">
    <ul class="nav-mobile-list">
      <li><a href="${rel}#diem-den">Điểm đến phổ biến</a></li>
      <li><a href="${rel}huong-dan-cai-dat-esim/">Hướng dẫn cài đặt eSIM</a></li>
      <li><a href="${rel}kiem-tra-esim/">Kiểm tra máy hỗ trợ eSIM</a></li>
      <li><a href="${rel}so-sanh-esim-va-sim-vat-ly/">So sánh eSIM hay SIM vật lý</a></li>
      <li><a href="${rel}so-sanh-esim-va-roaming/">So sánh eSIM hay Roaming</a></li>
      <li><a href="${rel}so-sanh-esim-va-wifi-di-dong/">So sánh eSIM hay Wi-Fi di động</a></li>
      <li><a href="${rel}hoi-dap/">Hỏi đáp thường gặp</a></li>
      <li><a href="${rel}chinh-sach/">Chính sách giao hàng &amp; hoàn tiền</a></li>
      <li><a href="${rel}doi-tac/">Chương trình đối tác</a></li>
    </ul>
  </nav>
</header>
"@
}

function Render-Footer($rel) {
    return @"
<footer class="site-footer">
  <div class="container">
    <div class="footer-grid">
      <div>
        <div class="footer-logo">
          <img src="${rel}assets/img/logo-full.png" alt="eSIM Lingling" width="160" height="89" loading="lazy">
        </div>
        <p><strong>eSIM Lingling – SIM Du Lịch Quốc Tế</strong></p>
        <p>Hạ cánh là có mạng – Quét mã là vi vu. Nhận mã QR eSIM qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ.</p>
        <p>Hoàn tiền 100% trong 3 ngày nếu bạn chưa quét mã QR eSIM. eSIM đã quét hoặc đã cài đặt thì không hoàn tiền, trừ khi lỗi do nhà cung cấp. Vui lòng kiểm tra điện thoại hỗ trợ eSIM trước khi đặt mua.</p>
      </div>
      <div>
        <h3>Hướng dẫn &amp; Chính sách</h3>
        <ul class="footer-links">
          <li><a href="${rel}huong-dan-cai-dat-esim/">Hướng dẫn cài đặt eSIM</a></li>
          <li><a href="${rel}kiem-tra-esim/">Kiểm tra điện thoại hỗ trợ eSIM</a></li>
          <li><a href="${rel}so-sanh-esim-va-sim-vat-ly/">So sánh: eSIM hay SIM vật lý?</a></li>
          <li><a href="${rel}so-sanh-esim-va-roaming/">So sánh: eSIM hay Roaming?</a></li>
          <li><a href="${rel}so-sanh-esim-va-wifi-di-dong/">So sánh: eSIM hay Wi-Fi di động?</a></li>
          <li><a href="${rel}chinh-sach/">Chính sách giao hàng &amp; hoàn tiền</a></li>
          <li><a href="${rel}hoi-dap/">Hỏi đáp thường gặp</a></li>
          <li><a href="${rel}doi-tac/">Chương trình đối tác &amp; giới thiệu</a></li>
        </ul>
      </div>
      <div>
        <h3>Liên hệ đặt eSIM</h3>
        <p>Zalo &amp; WhatsApp tư vấn: <strong><a href="$($config.zalo_url)" data-zalo-consult="1" style="color:#7DD3FC" rel="noopener noreferrer" target="_blank">$($config.zalo_display)</a></strong></p>
        <p>Giờ hỗ trợ: <strong>8:00 – 22:00 hằng ngày</strong></p>
        <p>Cập nhật giá ngày: <strong>$($config.price_updated_display)</strong></p>
        <div style="margin-top:10px;">
          $(Render-ContactPill "contact-pill--footer")
        </div>
      </div>
    </div>
    <div class="footer-scam-alert" role="note">
      <strong>Lưu ý an toàn:</strong> Chỉ chuyển khoản theo thông tin do eSIM Lingling gửi trong Zalo <strong>$($config.zalo_display)</strong>. Website không thu tiền trực tuyến và không yêu cầu nhập thông tin thẻ ngân hàng.
    </div>
    <div class="footer-bottom">
      <span>© 2026 eSIM Lingling – SIM Du Lịch Quốc Tế.</span>
      <span>Zalo / WhatsApp: $($config.zalo_display) · Hỗ trợ 8:00 – 22:00 hằng ngày</span>
    </div>
  </div>
</footer>
<div class="float-contacts" aria-label="Liên hệ nhanh">
  <a class="zalo-float" href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank" title="Chat Zalo $($config.zalo_display)" aria-label="Chat Zalo $($config.zalo_display)">$zaloIconSvg</a>
  <a class="wa-float" href="$($config.whatsapp_url)" data-wa-consult="1" rel="noopener noreferrer" target="_blank" title="Chat WhatsApp $($config.zalo_display)" aria-label="Chat WhatsApp $($config.zalo_display)">$waIconSvg</a>
</div>
<div class="toast" id="ll-toast" role="status" aria-live="polite" hidden></div>
"@
}

function Render-OrderModal($rel) {
    return @"
<div class="modal-backdrop" id="order-modal" role="dialog" aria-modal="true" aria-labelledby="order-modal-title" hidden>
  <div class="modal-panel">
    <div class="modal-head">
      <h2 id="order-modal-title">Đặt SIM / eSIM qua Zalo</h2>
      <button type="button" class="modal-close" id="order-close" aria-label="Đóng khung đặt hàng">×</button>
    </div>
    <div class="order-summary" aria-label="Tóm tắt gói đã chọn">
      <div class="order-summary-line"><span>Mã đơn:</span><strong id="sum-code">LL-0000-XXXX</strong></div>
      <div class="order-summary-line"><span>Điểm đến:</span><strong id="sum-dest">–</strong></div>
      <div class="order-summary-line"><span>Vùng áp dụng:</span><strong id="sum-region">–</strong></div>
      <div class="order-summary-line"><span>Loại SIM:</span><strong id="sum-type">eSIM</strong></div>
      <div class="order-summary-line"><span>Gói đã chọn:</span><strong id="sum-plan">–</strong></div>
      <div class="order-summary-line"><span>Tổng giá bán lẻ:</span><span class="order-summary-price" id="sum-price">0đ</span></div>
    </div>
    <form id="order-form" novalidate>
      <div class="form-group">
        <label for="order-qty">Số lượng SIM <span aria-hidden="true">*</span></label>
        <div class="qty-stepper">
          <button type="button" class="stepper-btn" id="order-qty-minus" aria-label="Giảm số lượng SIM">−</button>
          <input class="text-input stepper-input" id="order-qty" name="qty" type="number" inputmode="numeric" min="1" max="20" value="1" required>
          <button type="button" class="stepper-btn" id="order-qty-plus" aria-label="Tăng số lượng SIM">+</button>
        </div>
      </div>

      <div class="form-group">
        <label class="checkbox-row">
          <input type="checkbox" id="order-physical-check">
          <span><strong>Nhận SIM vật lý</strong> (giao tận nơi — bắt buộc điền SĐT &amp; địa chỉ, shop báo phí ship qua Zalo)</span>
        </label>
      </div>

      <div class="physical-sim-fields" id="physical-sim-fields" hidden>
        <div class="form-group">
          <label for="order-phone">Số điện thoại nhận SIM <span aria-hidden="true">*</span></label>
          <input class="text-input" id="order-phone" name="phone" type="tel" maxlength="20" autocomplete="tel" placeholder="Ví dụ: 0912345678">
        </div>
        <div class="form-group">
          <label for="order-address">Địa chỉ nhận SIM <span aria-hidden="true">*</span></label>
          <input class="text-input" id="order-address" name="address" type="text" maxlength="200" autocomplete="street-address" placeholder="Số nhà, đường, phường/xã, quận/huyện, tỉnh/TP">
        </div>
      </div>

      <div class="form-group">
        <label for="order-date">Ngày bắt đầu dùng <span style="font-weight:400;color:var(--muted);">(trong vòng 90 ngày tới)</span> <span aria-hidden="true">*</span></label>
        <input class="text-input" id="order-date" name="startDate" type="date" required>
      </div>

      <div class="form-group">
        <label for="order-name">Họ và tên (không bắt buộc)</label>
        <input class="text-input" id="order-name" name="name" type="text" maxlength="60" autocomplete="name" placeholder="Ví dụ: Nguyễn Minh Anh">
      </div>

      <div class="form-group">
        <label for="order-email">Email nhận mã QR (không bắt buộc)</label>
        <input class="text-input" id="order-email" name="email" type="email" maxlength="100" autocomplete="email" placeholder="tenban@email.com">
      </div>

      <div class="form-group" id="order-esim-group">
        <label class="checkbox-row">
          <input type="checkbox" id="order-esim-check" required>
          <span>Điện thoại của tôi hỗ trợ eSIM · <a href="${rel}kiem-tra-esim/" target="_blank" rel="noopener noreferrer">Kiểm tra ngay</a></span>
        </label>
      </div>

      <div class="preview-box">
        <div class="preview-head">
          <strong style="font-size:0.875rem;">Nội dung tin nhắn gửi Zalo</strong>
          <button type="button" class="btn btn-outline btn-sm" id="order-copy-btn">Sao chép</button>
        </div>
        <textarea class="preview-textarea" id="order-preview" readonly aria-label="Nội dung tin nhắn đặt hàng"></textarea>
      </div>

      <p class="form-error" id="order-error" role="alert"></p>
      <div class="modal-submit-row">
        <button type="submit" class="btn btn-primary btn-block">$zaloIconSvg<span>Gửi qua Zalo ($($config.zalo_display))</span></button>
        <button type="button" class="btn btn-whatsapp-outline btn-block" id="order-whatsapp-btn">$waIconSvg<span>Hoặc gửi qua WhatsApp</span></button>
      </div>
      <ol class="order-steps-mini">
        <li>Dán và gửi tin nhắn cho eSIM Lingling trên Zalo <strong>$($config.zalo_display)</strong>.</li>
        <li>Zalo tự gửi thông tin thanh toán, bạn chuyển khoản đúng số tiền và gửi ảnh bill.</li>
        <li id="order-step-delivery">Nhận mã QR eSIM qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ.</li>
      </ol>
    </form>
  </div>
</div>
"@
}

function Render-Layout($opts) {
    $rel = $opts.rel
    $title = $opts.title
    $desc = $opts.description
    if ($title.Length -gt 65) { throw "SEO STOP: Title too long ($($title.Length) chars): $title" }
    if ($desc.Length -gt 160) { throw "SEO STOP: Meta description too long ($($desc.Length) chars): $desc" }
    $canonical = $opts.canonical
    $jsonLdBlocks = ""
    foreach ($ld in $opts.jsonLd) {
        $jsonLdBlocks += "<script type=`"application/ld+json`">$ld</script>`n"
    }
    $extraData = if ($opts.extraScripts) { $opts.extraScripts } else { "" }
    $modalHtml = if ($opts.includeModal) { Render-OrderModal $rel } else { "" }
    return @"
<!DOCTYPE html>
<html lang="vi">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <title>$(Html-Escape $title)</title>
  <meta name="description" content="$(Html-Escape $desc)">
  <link rel="canonical" href="$canonical">
  <meta property="og:type" content="website">
  <meta property="og:locale" content="vi_VN">
  <meta property="og:site_name" content="eSIM Lingling">
  <meta property="og:title" content="$(Html-Escape $title)">
  <meta property="og:description" content="$(Html-Escape $desc)">
  <meta property="og:url" content="$canonical">
  <meta property="og:image" content="$($config.site_url)/assets/img/og-image.png">
  <meta property="og:image:width" content="1200">
  <meta property="og:image:height" content="630">
  <meta name="twitter:card" content="summary_large_image">
  <meta name="twitter:title" content="$(Html-Escape $title)">
  <meta name="twitter:description" content="$(Html-Escape $desc)">
  <meta name="twitter:image" content="$($config.site_url)/assets/img/og-image.png">
  <link rel="icon" href="${rel}assets/img/favicon.ico" sizes="any">
  <link rel="icon" type="image/png" href="${rel}assets/img/favicon-32.png" sizes="32x32">
  <link rel="icon" type="image/png" href="${rel}assets/img/favicon-48.png" sizes="48x48">
  <link rel="apple-touch-icon" href="${rel}assets/img/apple-touch-icon.png">
  <link rel="stylesheet" href="${rel}src/css/style.css?v=20261212b">
  $jsonLdBlocks
</head>
<body>
$(Render-Header $rel $opts.activeNav)
<main id="main-content">
$($opts.body)
</main>
$(Render-Footer $rel)
$modalHtml
$extraData
<script src="${rel}src/js/app.js?v=20261212b" defer></script>
</body>
</html>
"@
}

$orgJsonLd = ([ordered]@{
    "@context" = "https://schema.org"
    "@type" = "Organization"
    name = $config.brand_full
    url = $config.site_url + "/"
    logo = $config.site_url + "/assets/img/logo-full.png"
    contactPoint = [ordered]@{
        "@type" = "ContactPoint"
        telephone = "+84866913918"
        contactType = "customer service"
        availableLanguage = @("Vietnamese")
        url = $config.zalo_url
    }
} | ConvertTo-Json -Depth 6 -Compress)

$webSiteJsonLd = ([ordered]@{
    "@context" = "https://schema.org"
    "@type" = "WebSite"
    name = $config.brand
    url = $config.site_url + "/"
    inLanguage = "vi"
} | ConvertTo-Json -Depth 4 -Compress)

function Build-BreadcrumbLd($items) {
    $list = @()
    for ($i = 0; $i -lt $items.Count; $i++) {
        $list += [ordered]@{
            "@type" = "ListItem"
            position = $i + 1
            name = $items[$i].name
            item = $items[$i].url
        }
    }
    return ([ordered]@{
        "@context" = "https://schema.org"
        "@type" = "BreadcrumbList"
        itemListElement = $list
    } | ConvertTo-Json -Depth 6 -Compress)
}

function Build-FaqLd($faqs) {
    $entities = @()
    foreach ($f in $faqs) {
        $entities += [ordered]@{
            "@type" = "Question"
            name = $f.q
            acceptedAnswer = [ordered]@{
                "@type" = "Answer"
                text = $f.a
            }
        }
    }
    return ([ordered]@{
        "@context" = "https://schema.org"
        "@type" = "FAQPage"
        mainEntity = $entities
    } | ConvertTo-Json -Depth 6 -Compress)
}

# =========================================================================
# 2. BUILD HOMEPAGE (/index.html)
# =========================================================================
$homeChipsHtml = ""
foreach ($slug in $config.featured_chips) {
    $d = $visibleDests | Where-Object { $_.slug -eq $slug } | Select-Object -First 1
    if ($null -eq $d) { continue }
    $activeCls = if ($slug -eq "nhat-ban") { " is-active" } else { "" }
    $pressed = if ($slug -eq "nhat-ban") { "true" } else { "false" }
    $homeChipsHtml += "<button type=`"button`" class=`"chip$activeCls`" data-dest-chip=`"$slug`" aria-pressed=`"$pressed`"><img class=`"flag-icon`" src=`"./assets/img/flags/$slug.svg`" alt=`"$(Html-Escape $d.name)`" width=`"24`" height=`"18`"><span>$(Html-Escape $d.name)</span></button>`n"
}

$destCardsHtml = ""
foreach ($d in $visibleDests) {
    $regCount = $d.regions.Count
    $regHint = if ($regCount -gt 1) { "$regCount vùng lựa chọn" } else { "Gói ngày, tổng &amp; không giới hạn" }
    $destCardsHtml += @"
<a class="dest-card" href="./esim-$($d.slug)/">
  <div class="dest-card-top">
    <img class="flag-icon flag-icon--lg" src="./assets/img/flags/$($d.slug).svg" alt="$(Html-Escape $d.name)" width="32" height="24" loading="lazy">
    <span class="dest-name">$(Html-Escape $d.name)</span>
  </div>
  <div>
    <div class="dest-price">từ $(Format-VND $d.min_price)</div>
    <div class="dest-meta">$regHint</div>
  </div>
</a>
"@
}

$homeFaqs = @(
    @{ q = "eSIM du lịch là gì và có giữ được SIM chính nhận OTP không?"; a = "eSIM là SIM điện tử cài trực tiếp bằng cách quét mã QR, không cần tháo lắp SIM vật lý. SIM Việt Nam của bạn vẫn giữ nguyên trong máy để nhận SMS OTP ngân hàng bình thường." },
    @{ q = "Khi nào nên quét mã cài đặt eSIM?"; a = "Bạn nên cài eSIM khi đang có Wi-Fi ổn định (trước ngày bay 1 ngày), sau đó tạm tắt đường dây eSIM. Khi hạ cánh tới điểm đến, bật eSIM và bật Chuyển vùng dữ liệu để bắt đầu dùng mạng." },
    @{ q = "Sau khi chuyển khoản bao lâu tôi nhận được mã QR?"; a = "Nhận mã QR eSIM qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ." },
    @{ q = "Nếu hủy chuyến có được hoàn tiền không?"; a = "Hoàn tiền 100% trong 3 ngày nếu bạn chưa quét mã QR eSIM. eSIM đã quét hoặc đã cài đặt vào máy thì không hoàn tiền, trừ khi lỗi do nhà cung cấp." }
)

$homeFaqHtml = ""
foreach ($f in $homeFaqs) {
    $homeFaqHtml += "<details class=`"faq-item`"><summary>$(Html-Escape $f.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $f.a)</p></div></details>`n"
}

function Format-PlanNote($plan) {
    $dailyStd = "Hết data trong ngày thì mất kết nối đến khi sang ngày mới. (Gợi ý kết hợp dùng Wi-Fi)"
    if ($plan.note) {
        if ($plan.note -like "*Hết data trong ngày thì mất kết nối đến khi sang ngày mới*" -and $plan.note -notlike "*Wi-Fi*") {
            return $dailyStd
        }
        return $plan.note
    }
    if ($plan.family -eq "Theo ngày") { return $dailyStd }
    if ($plan.family -eq "Unlimited") { return "Không bị ngắt kết nối trong suốt thời hạn gói." }
    return "Dùng chung tổng dung lượng cho cả chuyến đi."
}

# Pre-render instant default cards for Homepage (Nhật Bản, 5 ngày)
$homeDefaultDest = $destObjects[$visibleDests[0].slug]
$homeDefaultRegion = $homeDefaultDest.regions[0]
$homeDefaultCards = Get-RecommendCards $homeDefaultRegion 5 "vua"
$homePreRecHtml = ""
foreach ($c in $homeDefaultCards) {
    $item = $c.item
    $popCls = if ($c.tierKey -eq "pho-bien") { " rec-card--popular" } else { "" }
    $ctaCls = if ($c.tierKey -eq "pho-bien" -or $homeDefaultCards.Count -eq 1) { "btn btn-primary btn-block" } else { "btn btn-cta-secondary btn-block" }
    $dayLabel = if ($item.effectiveDays -gt 5) { "$($item.plan.family) · Áp dụng mốc $($item.effectiveDays) ngày" } else { "$($item.plan.family) · $($item.effectiveDays) ngày" }
    $noteTxt = Format-PlanNote $item.plan
    $expTxt = if ($item.plan.family -eq "Unlimited") { "Thoải mái lướt web, bản đồ, mạng xã hội và gọi video cả chuyến không lo hết data." } else { "Đủ cho bản đồ, nhắn tin, lướt mạng xã hội và gọi video hằng ngày." }
    $homePreRecHtml += @"
<article class="rec-card$popCls">
  <div class="rec-card-head">
    <div class="rec-card-meta">
      <div class="rec-badge-row"><span class="rec-badge">$(Html-Escape $c.tier)</span></div>
      <h3 class="rec-title">$(Html-Escape $item.plan.label)</h3>
      <p class="rec-family">$(Html-Escape $dayLabel)</p>
    </div>
    <div class="rec-price-box">
      <div class="rec-price">$(Format-VND $item.price)</div>
      <div class="rec-per-day">Khoảng $(Format-VND $item.pricePerDay)/ngày</div>
    </div>
  </div>
  <p class="rec-explain">$(Html-Escape $expTxt)</p>
  <p class="rec-note">$(Html-Escape $noteTxt)</p>
  <div class="rec-footer">
    <label class="physical-sim-opt"><input type="checkbox" data-card-physical="1"><span>SIM vật lý<span class="physical-sim-sub"> (giao tận nơi)</span></span></label>
    <button type="button" class="$ctaCls" data-pick-plan="1" data-dest-name="$(Html-Escape $homeDefaultDest.name)" data-region-name="$(Html-Escape $homeDefaultRegion.name)" data-plan-label="$(Html-Escape $item.plan.label)" data-days="$($item.effectiveDays)" data-price="$($item.price)">Đặt qua Zalo</button>
    <a class="rec-detail-link" href="./esim-$($homeDefaultDest.slug)/?days=5#bang-gia">Xem bảng giá chi tiết $(Html-Escape $homeDefaultDest.name)</a>
  </div>
</article>
"@
}

$homeBody = @"
<section class="hero">
  <div class="container">
    <div class="hero-badge"><span class="hero-badge-dot" aria-hidden="true"></span><span>eSIM Lingling · 100+ điểm đến · Nhận mã QR trong 5–15 phút</span></div>
    <h1>Hạ cánh là có mạng – Quét mã là vi vu.</h1>
    <p class="hero-sub">eSIM du lịch 100+ điểm đến. Nhận mã QR qua email trong 5–15 phút (8:00 – 22:00 hằng ngày),<br>giữ nguyên SIM chính để nhận OTP.</p>

    <div class="finder-card" id="home-finder">
      <div class="finder-split">
        <div class="finder-controls">
          <div class="finder-inputs-row">
            <div>
              <label class="field-label" for="finder-dest-input">1. Bạn đi đâu?</label>
              <div class="input-wrap">
                <input class="text-input" id="finder-dest-input" type="text" value="$(Html-Escape $homeDefaultDest.name)" autocomplete="off" placeholder="Nhập tên nước (nhat, korea...)" aria-label="Tìm điểm đến">
                <ul class="autocomplete-list" id="finder-dest-list" hidden role="listbox" aria-label="Gợi ý điểm đến"></ul>
              </div>
            </div>
            <div>
              <label class="field-label" for="finder-days">2. Mấy ngày?</label>
              <div class="stepper">
                <button type="button" class="stepper-btn" id="days-minus" aria-label="Giảm 1 ngày">−</button>
                <input class="text-input stepper-input" id="finder-days" type="number" inputmode="numeric" min="1" max="60" value="5" aria-label="Số ngày đi">
                <button type="button" class="stepper-btn" id="days-plus" aria-label="Tăng 1 ngày">+</button>
              </div>
            </div>
          </div>

          <div class="chip-row" role="group" aria-label="Điểm đến nhanh">
            $homeChipsHtml
          </div>

          <div class="chip-row" role="group" aria-label="Số ngày phổ biến">
            <button type="button" class="chip" data-day-chip="3" aria-pressed="false">3 ngày</button>
            <button type="button" class="chip is-active" data-day-chip="5" aria-pressed="true">5 ngày</button>
            <button type="button" class="chip" data-day-chip="7" aria-pressed="false">7 ngày</button>
            <button type="button" class="chip" data-day-chip="10" aria-pressed="false">10 ngày</button>
            <button type="button" class="chip" data-day-chip="15" aria-pressed="false">15 ngày</button>
            <button type="button" class="chip" data-day-chip="30" aria-pressed="false">30 ngày</button>
          </div>

          <div class="field-warning" id="days-over30" hidden>
            Chuyến đi dài? Nhắn Zalo <strong>$($config.zalo_display)</strong> để được báo giá riêng.
          </div>

          <div class="finder-desktop-extra">
            $(Render-ContactPill "")
            <a class="nav-link" style="padding:0 6px;font-size:0.875rem;" href="./kiem-tra-esim/">Kiểm tra máy hỗ trợ eSIM →</a>
          </div>
        </div>

        <div class="home-instant-results" id="home-instant-results">
          <div class="home-instant-head">
            <div>
              <h2>Gói gợi ý cho bạn</h2>
              <p id="home-rec-summary">Gợi ý cho $(Html-Escape $homeDefaultRegion.name) · 5 ngày</p>
            </div>
            <a id="home-full-table-link" class="nowrap-link hide-xs" style="font-size:0.875rem;font-weight:700;" href="./esim-$($homeDefaultDest.slug)/?days=5#bang-gia">xem bảng giá chi tiết $(Html-Escape $homeDefaultDest.name)</a>
          </div>
          <div class="tabs-bar" id="home-region-tabs" role="tablist" aria-label="Chọn vùng áp dụng" hidden></div>
          <div class="callout" id="home-region-note" hidden></div>
          <div class="rec-grid" id="home-rec-cards">
            $homePreRecHtml
          </div>
          <div class="full-table-cta-wrap">
            <a id="home-full-table-cta" class="btn-full-table-cta" href="./esim-$($homeDefaultDest.slug)/?days=5#bang-gia">Xem bảng giá chi tiết $(Html-Escape $homeDefaultDest.name) (1–30 ngày) →</a>
          </div>
        </div>
      </div>
    </div>
  </div>
</section>

<section class="section" aria-label="Cam kết dịch vụ">
  <div class="container">
    <div class="trust-grid">
      <div class="trust-item">
        <div class="trust-icon" aria-hidden="true">5–15p</div>
        <div>
          <p class="trust-title">Nhận mã QR trong 5–15 phút</p>
          <p class="trust-desc">Hỗ trợ 8:00 – 22:00 hằng ngày, hỗ trợ chậm hơn ngoài khung giờ.</p>
        </div>
      </div>
      <div class="trust-item">
        <div class="trust-icon" aria-hidden="true">OTP</div>
        <div>
          <p class="trust-title">Giữ nguyên SIM chính</p>
          <p class="trust-desc">Không cần tháo lắp SIM vật lý, nhận tin nhắn OTP ngân hàng bình thường.</p>
        </div>
      </div>
      <div class="trust-item">
        <div class="trust-icon" aria-hidden="true">100%</div>
        <div>
          <p class="trust-title">Hoàn tiền 100% trong 3 ngày</p>
          <p class="trust-desc">Áp dụng khi bạn chưa quét mã QR eSIM, yên tâm đặt sớm trước chuyến đi.</p>
        </div>
      </div>
      <div class="trust-item">
        <div class="trust-icon" aria-hidden="true">1:1</div>
        <div>
          <p class="trust-title">Hỗ trợ cài đặt qua Zalo</p>
          <p class="trust-desc">Hướng dẫn từng bước cho iPhone &amp; Android, có cả tùy chọn SIM vật lý.</p>
        </div>
      </div>
    </div>
  </div>
</section>

<section class="section section--alt" id="diem-den">
  <div class="container">
    <div class="section-head">
      <h2>Điểm đến phổ biến</h2>
      <p>Chọn quốc gia để xem bảng giá đầy đủ từ 1 đến 30 ngày. Cập nhật giá ngày $($config.price_updated_display).</p>
    </div>
    <div class="dest-grid">
      $destCardsHtml
    </div>
    <div class="callout callout--blue" style="margin-top:20px;margin-bottom:0;">
      <strong>Tìm điểm đến khác trong 100+ nước (Châu Âu, Đông Nam Á, Úc...)?</strong> Nhắn Zalo <a href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank"><strong>$($config.zalo_display)</strong></a> để eSIM Lingling báo giá chi tiết và danh sách nước cụ thể ngay trong ít phút.
    </div>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="section-head">
      <h2>3 bước mua và cài đặt eSIM cực nhanh</h2>
      <p>Không cần tài khoản, không cần tháo SIM, thao tác gọn trong vài phút trên điện thoại.</p>
    </div>
    <div class="steps-grid">
      <div class="step-card">
        <div class="step-num">1</div>
        <h3>Chọn gói và gửi tin Zalo</h3>
        <p>Chọn điểm đến, số ngày và gói phù hợp. Website soạn sẵn tin nhắn kèm mã đơn để bạn dán gửi sang Zalo <strong>$($config.zalo_display)</strong>.</p>
      </div>
      <div class="step-card">
        <div class="step-num">2</div>
        <h3>Chuyển khoản và nhận mã QR</h3>
        <p>Zalo tự gửi thông tin thanh toán. Bạn chuyển khoản, gửi ảnh bill và nhận mã QR eSIM qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ.</p>
      </div>
      <div class="step-card">
        <div class="step-num">3</div>
        <h3>Quét mã QR và bật mạng khi tới nơi</h3>
        <p>Quét mã cài sẵn tại nhà khi có Wi-Fi, tạm tắt eSIM rồi bật lại kèm <strong>Chuyển vùng dữ liệu</strong> khi máy bay hạ cánh. <a href="./huong-dan-cai-dat-esim/">Xem hướng dẫn chi tiết</a>.</p>
      </div>
    </div>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="section-head">
      <h2>Đang phân vân chọn cách vào mạng khi đi nước ngoài?</h2>
      <p>Xem nhanh bảng so sánh ngắn gọn giúp bạn chọn đúng phương án tiết kiệm và tiện nhất.</p>
    </div>
    <div class="compare-links-grid">
      <a class="compare-link-card" href="./so-sanh-esim-va-sim-vat-ly/">
        <strong>eSIM hay SIM vật lý?</strong>
        <span>So sánh thời gian nhận, cách cài đặt, giữ SIM chính nhận OTP và khi nào nên chọn SIM vật lý.</span>
      </a>
      <a class="compare-link-card" href="./so-sanh-esim-va-roaming/">
        <strong>eSIM hay Roaming nhà mạng?</strong>
        <span>So sánh kiểm soát chi phí trọn gói, tránh cước roaming ngoài ý muốn và cách giữ số Việt Nam.</span>
      </a>
      <a class="compare-link-card" href="./so-sanh-esim-va-wifi-di-dong/">
        <strong>eSIM hay Wi-Fi di động (cục phát)?</strong>
        <span>So sánh sự gọn nhẹ, không cần đặt cọc/sạc pin, tách đoàn vẫn có mạng và chia sẻ nhóm đông.</span>
      </a>
    </div>
  </div>
</section>

<section class="section section--alt">
  <div class="container">
    <div class="section-head">
      <h2>Câu hỏi thường gặp</h2>
      <p>Những điều khách hàng mới dùng eSIM quan tâm nhất trước khi khởi hành.</p>
    </div>
    <div class="faq-list">
      $homeFaqHtml
    </div>
    <p style="margin-top:16px;"><a class="btn btn-outline btn-sm" href="./hoi-dap/">Xem tất cả câu hỏi đáp</a></p>
  </div>
</section>
"@

# Build compact all-dest payload for instant homepage recommendations
$allDestPayload = @()
foreach ($d in $visibleDests) {
    $obj = $destObjects[$d.slug]
    $allDestPayload += [ordered]@{
        slug = $obj.slug
        name = $obj.name
        min_price = $d.min_price
        regions = $obj.regions
    }
}
$allDestJson = ($allDestPayload | ConvertTo-Json -Depth 10 -Compress)
$homeHtml = Render-Layout @{
    rel = "./"
    activeNav = "dest"
    title = "eSIM Du Lịch Quốc Tế giá rẻ 100+ nước | eSIM Lingling"
    description = "eSIM du lịch 100+ điểm đến Nhật, Hàn, Thái, Trung Quốc, Singapore... Nhận mã QR trong 5–15 phút qua Zalo 0866.913.918, giữ SIM chính nhận OTP."
    canonical = $config.site_url + "/"
    jsonLd = @($orgJsonLd, $webSiteJsonLd, (Build-FaqLd $homeFaqs))
    body = $homeBody
    includeModal = $true
    extraScripts = "<script type=`"application/json`" id=`"all-dest-data`">$allDestJson</script>"
}
Write-Utf8 (Join-Path $RepoRoot "index.html") $homeHtml

# =========================================================================
# 3. BUILD DESTINATION PAGES (/esim-{slug}/index.html)
# =========================================================================
$familyDescs = @{
    "Theo ngày" = "Mỗi ngày có hạn mức data riêng; hết data trong ngày thì mất kết nối đến khi sang ngày mới. (Gợi ý kết hợp dùng Wi-Fi)"
    "Unlimited" = "Kết nối liên tục không lo gián đoạn trong suốt thời hạn gói. Mỗi gói ghi rõ phần tốc độ cao và tốc độ duy trì sau đó."
    "Data tổng" = "Dung lượng dùng chung cho cả chuyến đi, bán theo các mốc ngày có sẵn. Hết dung lượng sẽ áp dụng đúng theo ghi chú của từng gói."
}
$milestones = @(3, 5, 7, 10, 15, 30)

foreach ($dMeta in $visibleDests) {
    $slug = $dMeta.slug
    $dest = $destObjects[$slug]
    $editorial = $contentMap.$slug

    $allPrices = @()
    foreach ($r in $dest.regions) {
        foreach ($p in $r.plans) {
            foreach ($prop in $p.prices.PSObject.Properties) { $allPrices += [int]$prop.Value }
        }
    }
    $minPrice = ($allPrices | Measure-Object -Minimum).Minimum
    $maxPrice = ($allPrices | Measure-Object -Maximum).Maximum
    $minStr = Format-VND $minPrice

    # Multi-region tabs
    $regionTabsHtml = ""
    if ($dest.regions.Count -gt 1) {
        $regionTabsHtml = "<div class=`"tabs-bar`" role=`"tablist`" aria-label=`"Chọn vùng áp dụng`">`n"
        for ($i = 0; $i -lt $dest.regions.Count; $i++) {
            $reg = $dest.regions[$i]
            $act = if ($i -eq 0) { " is-active" } else { "" }
            $sel = if ($i -eq 0) { "true" } else { "false" }
            $regionTabsHtml += "<button type=`"button`" class=`"tab-btn$act`" role=`"tab`" data-region-tab=`"$($reg.id)`" aria-selected=`"$sel`">$(Html-Escape $reg.name)</button>`n"
        }
        $regionTabsHtml += "</div>"
    }

    # Special helper notice for Singapore / Malaysia / China / Europe / SEA
    $regionSpecialNote = ""
    if ($slug -eq "singapore" -or $slug -eq "malaysia") {
        $regionSpecialNote = "<div class=`"callout`"><strong>Mẹo tiết kiệm:</strong> Các vùng đa quốc gia (như <strong>Singapore + Malaysia</strong>, <strong>Singapore + Malaysia + Thái Lan</strong>) được đưa lên đầu vì dùng tốt ngay tại $(Html-Escape $dest.name) với rất nhiều mốc ngày và giá thấp hơn nhiều so với gói đơn lẻ.</div>"
    } elseif ($slug -eq "trung-quoc") {
        $regionSpecialNote = "<div class=`"callout`"><strong>Dùng trực tiếp Google, Facebook, Zalo không cần VPN.</strong> Riêng nhu cầu <strong>TikTok</strong> hãy chọn tab <strong>Trung Quốc đại lục TikTok</strong>; đi qua Hồng Kông/Macao chọn tab <strong>Trung Quốc + Hồng Kông + Macao</strong>.</div>"
    } elseif ($slug -eq "chau-au" -or $slug -eq "dong-nam-a") {
        $regionSpecialNote = "<div class=`"callout callout--warn`"><strong>Lưu ý danh sách nước:</strong> Nhắn Zalo <a href=`"$($config.zalo_url)`" data-zalo-consult=`"1`" rel=`"noopener noreferrer`" target=`"_blank`"><strong>$($config.zalo_display)</strong></a> để biết danh sách nước cụ thể của từng nhóm vùng trước khi đặt.</div>"
    }

    # Pre-rendered default recommendations (Region 0, 5 days, Vừa)
    $defaultRegion = $dest.regions[0]
    $defaultCards = Get-RecommendCards $defaultRegion 5 "vua"
    $preRecHtml = ""
    foreach ($c in $defaultCards) {
        $item = $c.item
        $popCls = if ($c.tierKey -eq "pho-bien") { " rec-card--popular" } else { "" }
        $ctaCls = if ($c.tierKey -eq "pho-bien" -or $defaultCards.Count -eq 1) { "btn btn-primary btn-block" } else { "btn btn-cta-secondary btn-block" }
        $tkBadgeHtml = if ($defaultRegion.id -eq "trung-quoc-dai-luc-tiktok" -or ($item.plan.note -like "*TikTok*")) { '<span class="rec-badge rec-badge--tiktok">✓ Dùng được TikTok</span>' } else { '' }
        $dayLabel = if ($item.effectiveDays -gt 5) { "$($item.plan.family) · Áp dụng mốc $($item.effectiveDays) ngày" } else { "$($item.plan.family) · $($item.effectiveDays) ngày" }
        $noteTxt = Format-PlanNote $item.plan
        $expTxt = if ($item.plan.family -eq "Unlimited") { "Thoải mái lướt web, bản đồ, mạng xã hội và gọi video cả chuyến không lo hết data." } else { "Đủ cho bản đồ, nhắn tin, lướt mạng xã hội và gọi video hằng ngày." }
        $preRecHtml += @"
<article class="rec-card$popCls">
  <div class="rec-card-head">
    <div class="rec-card-meta">
      <div class="rec-badge-row"><span class="rec-badge">$(Html-Escape $c.tier)</span>$tkBadgeHtml</div>
      <h3 class="rec-title">$(Html-Escape $item.plan.label)</h3>
      <p class="rec-family">$(Html-Escape $dayLabel)</p>
    </div>
    <div class="rec-price-box">
      <div class="rec-price">$(Format-VND $item.price)</div>
      <div class="rec-per-day">Khoảng $(Format-VND $item.pricePerDay)/ngày</div>
    </div>
  </div>
  <p class="rec-explain">$(Html-Escape $expTxt)</p>
  <p class="rec-note">$(Html-Escape $noteTxt)</p>
  <div class="rec-footer">
    <label class="physical-sim-opt"><input type="checkbox" data-card-physical="1"><span>SIM vật lý<span class="physical-sim-sub"> (giao tận nơi)</span></span></label>
    <button type="button" class="$ctaCls" data-pick-plan="1" data-dest-name="$(Html-Escape $dest.name)" data-region-name="$(Html-Escape $defaultRegion.name)" data-plan-label="$(Html-Escape $item.plan.label)" data-days="$($item.effectiveDays)" data-price="$($item.price)">Đặt qua Zalo</button>
    <a class="rec-detail-link" href="#plan-$($item.plan.id)">Xem chi tiết gói trong bảng giá</a>
  </div>
</article>
"@
    }

    # Full static price tables per region
    $tablesHtml = ""
    for ($ri = 0; $ri -lt $dest.regions.Count; $ri++) {
        $reg = $dest.regions[$ri]
        $hiddenAttr = if ($ri -eq 0) { "" } else { " hidden" }
        $dayOptions = ""
        for ($dayOpt = 1; $dayOpt -le 30; $dayOpt++) {
            $selOpt = if ($dayOpt -eq 4) { " selected" } else { "" }
            $dayOptions += "<option value=`"$dayOpt`"$selOpt>$dayOpt ngày</option>"
        }

        $familiesHtml = ""
        $jumpLinksHtml = ""
        $famSlugMap = @{ "Theo ngày" = "theo-ngay"; "Unlimited" = "unlimited"; "Data tổng" = "data-tong" }
        foreach ($famName in @("Theo ngày", "Unlimited", "Data tổng")) {
            $famPlans = @($reg.plans | Where-Object { $_.family -eq $famName })
            if ($famPlans.Count -eq 0) { continue }
            $famTitle = if ($famName -eq "Theo ngày") { "Data theo ngày" } else { $famName }
            $famAnchor = "fam-$($reg.id)-$($famSlugMap[$famName])"
            $jumpLinksHtml += "<a class=`"family-jump-link`" href=`"#$famAnchor`">$famTitle ($($famPlans.Count))</a>`n"
            $rowsHtml = ""
            foreach ($p in $famPlans) {
                $displayNote = if ($p.note) { Format-PlanNote $p } else { "" }
                $noteSpan = if ($displayNote) { "<span class=`"plan-cell-note`">$(Html-Escape $displayNote)</span>" } else { "" }
                $cellsHtml = ""
                foreach ($m in $milestones) {
                    $mk = [string]$m
                    if ($p.prices.PSObject.Properties.Name -contains $mk) {
                        $pv = [int]$p.prices.$mk
                        $cellsHtml += "<td><button type=`"button`" class=`"price-pick-btn`" data-pick-plan=`"1`" data-region-name=`"$(Html-Escape $reg.name)`" data-plan-label=`"$(Html-Escape $p.label)`" data-days=`"$m`" data-price=`"$pv`">$(Format-VND $pv)</button></td>"
                    } else {
                        $cellsHtml += "<td><span class=`"price-empty`">–</span></td>"
                    }
                }
                # Default custom day column = 4 days pre-rendered
                $p4 = Get-PlanPriceForDays $p 4
                $c4Html = if ($null -ne $p4) {
                    "<button type=`"button`" class=`"price-pick-btn`" data-pick-plan=`"1`" data-region-name=`"$(Html-Escape $reg.name)`" data-plan-label=`"$(Html-Escape $p.label)`" data-days=`"$($p4.effectiveDays)`" data-price=`"$($p4.price)`">$(Format-VND $p4.price)</button>"
                } else { "<span class=`"price-empty`">–</span>" }

                $rowsHtml += "<tr id=`"plan-$($p.id)`"><td><span class=`"plan-cell-name`">$(Html-Escape $p.label)</span>$noteSpan</td>$cellsHtml<td data-custom-price-cell=`"$($p.id)`">$c4Html</td></tr>`n"
            }

            $familiesHtml += @"
<div class="family-block" id="$famAnchor">
  <h3>$famTitle</h3>
  <p class="family-desc">$($familyDescs[$famName])</p>
  <p class="table-scroll-hint" aria-hidden="true">← Vuốt ngang bảng để xem thêm mốc ngày &amp; cột Số ngày khác →</p>
  <div class="table-scroll">
    <table class="price-table">
      <thead>
        <tr>
          <th scope="col">Gói data</th>
          <th scope="col">3 ngày</th>
          <th scope="col">5 ngày</th>
          <th scope="col">7 ngày</th>
          <th scope="col">10 ngày</th>
          <th scope="col">15 ngày</th>
          <th scope="col">30 ngày</th>
          <th scope="col" data-custom-day-head="1">4 ngày</th>
        </tr>
      </thead>
      <tbody>
        $rowsHtml
      </tbody>
    </table>
  </div>
</div>
"@
        }

        $jumpBarHtml = if ($jumpLinksHtml) { "<nav class=`"family-jump-bar`" aria-label=`"Nhảy nhanh tới nhóm gói`">$jumpLinksHtml</nav>" } else { "" }

        $tablesHtml += @"
<div data-region-panel="$($reg.id)"$hiddenAttr>
  <div class="table-toolbar">
    <p style="margin:0;font-weight:700;">Bảng giá vùng: $(Html-Escape $reg.name) <span style="font-weight:400;color:var(--muted);">(chạm vào ô giá để đặt ngay)</span></p>
    <label class="custom-day-picker">
      <span>Số ngày khác (1–30):</span>
      <select data-custom-day-select="$($reg.id)" aria-label="Chọn số ngày khác cho vùng $(Html-Escape $reg.name)">
        $dayOptions
      </select>
    </label>
  </div>
  $jumpBarHtml
  $familiesHtml
</div>
"@
    }

    # Editorial Q&A sections (H3 customer questions + short bullets for SEO & AI readability)
    $introHtml = ""
    foreach ($sec in $editorial.sections) {
        $introHtml += "<h3>$(Html-Escape $sec.h3)</h3>`n<ul>`n"
        foreach ($b in $sec.bullets) {
            $introHtml += "  <li>$(Html-Escape $b)</li>`n"
        }
        $introHtml += "</ul>`n"
    }

    # FAQs
    $destFaqHtml = ""
    foreach ($f in $editorial.faqs) {
        $destFaqHtml += "<details class=`"faq-item`"><summary>$(Html-Escape $f.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $f.a)</p></div></details>`n"
    }

    # Related visible destinations (4-6)
    $relatedHtml = ""
    foreach ($rSlug in $editorial.related) {
        $rd = $visibleDests | Where-Object { $_.slug -eq $rSlug } | Select-Object -First 1
        if ($null -eq $rd) { continue }
        $relatedHtml += @"
<a class="dest-card" href="../esim-$($rd.slug)/">
  <div class="dest-card-top">
    <img class="flag-icon flag-icon--lg" src="../assets/img/flags/$($rd.slug).svg" alt="$(Html-Escape $rd.name)" width="32" height="24" loading="lazy">
    <span class="dest-name">$(Html-Escape $rd.name)</span>
  </div>
  <div class="dest-price">từ $(Format-VND $rd.min_price)</div>
</a>
"@
    }

    $destBody = @"
<section class="hero" style="padding-bottom:28px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">eSIM $(Html-Escape $dest.name)</li>
      </ol>
    </nav>
    <div style="display:flex;align-items:center;gap:12px;margin-bottom:8px;">
      <img class="flag-icon flag-icon--lg" src="../assets/img/flags/$slug.svg" alt="$(Html-Escape $dest.name)" width="32" height="24">
      <h1 style="margin:0;">eSIM $(Html-Escape $dest.name) – giá từ $minStr</h1>
    </div>
    <p class="hero-sub" style="margin-bottom:16px;">Nhận mã QR qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), giữ nguyên SIM chính nhận OTP, hoàn tiền 100% trong 3 ngày nếu chưa quét mã. <span class="price-updated-tag">Cập nhật giá ngày $($config.price_updated_display).</span></p>

    <div class="finder-card">
      $regionTabsHtml
      $regionSpecialNote
      <div class="finder-grid finder-grid--dest">
        <div>
          <label class="field-label" for="dest-days">Số ngày đi (1 – 30 ngày)</label>
          <div class="dest-days-inline">
            <div class="stepper">
              <button type="button" class="stepper-btn" id="dest-days-minus" aria-label="Giảm 1 ngày">−</button>
              <input class="text-input stepper-input" id="dest-days" type="number" inputmode="numeric" min="1" max="60" value="5" aria-label="Số ngày đi">
              <button type="button" class="stepper-btn" id="dest-days-plus" aria-label="Tăng 1 ngày">+</button>
            </div>
            <div class="chip-row" role="group" aria-label="Chọn nhanh số ngày">
              <button type="button" class="chip" data-dest-day-chip="3" aria-pressed="false">3 ngày</button>
              <button type="button" class="chip is-active" data-dest-day-chip="5" aria-pressed="true">5 ngày</button>
              <button type="button" class="chip" data-dest-day-chip="7" aria-pressed="false">7 ngày</button>
              <button type="button" class="chip" data-dest-day-chip="10" aria-pressed="false">10 ngày</button>
              <button type="button" class="chip" data-dest-day-chip="15" aria-pressed="false">15 ngày</button>
              <button type="button" class="chip" data-dest-day-chip="30" aria-pressed="false">30 ngày</button>
            </div>
          </div>
          <div class="field-warning" id="dest-days-over30" hidden>
            Chuyến đi dài? Nhắn Zalo <strong>$($config.zalo_display)</strong> để được báo giá riêng.
          </div>
        </div>
      </div>
    </div>
  </div>
</section>

<section class="section" id="goi-goi-y">
  <div class="container">
    <div class="section-head">
      <h2>Gói gợi ý cho bạn <span class="section-sub-inline">hoặc <a href="#bang-gia">kéo xuống xem bảng giá chi tiết</a></span></h2>
      <p id="rec-summary">Gợi ý cho $(Html-Escape $defaultRegion.name) · 5 ngày</p>
    </div>
    <div class="rec-grid" id="rec-cards-container">
      $preRecHtml
    </div>
    <div class="full-table-cta-wrap">
      <a class="btn-full-table-cta" href="#bang-gia">Xem bảng giá chi tiết $(Html-Escape $dest.name) (1–30 ngày) ↓</a>
    </div>
  </div>
</section>

<section class="section section--alt" id="bang-gia">
  <div class="container">
    <div class="section-head">
      <h2>Bảng giá đầy đủ eSIM $(Html-Escape $dest.name)</h2>
      <p>Giá bán lẻ trọn gói (VNĐ). Chạm vào bất kỳ ô giá nào để đặt nhanh qua Zalo $($config.zalo_display) (có tùy chọn nhận SIM vật lý trong khung đặt).</p>
    </div>
    $tablesHtml
    <div class="callout callout--blue" style="margin-top:20px;margin-bottom:0;">
      <p style="margin:0 0 8px;"><strong>Lưu ý về ngày lịch &amp; gói 24 giờ:</strong> Các gói trên trang tính theo ngày lịch (Natural day) bắt đầu từ lúc kích hoạt tại điểm đến đến 24h cùng ngày là hết 1 ngày.</p>
      <p style="margin:0;">Nếu bạn cần <a href="$($config.zalo_url)" data-zalo-consult="1" data-zalo-topic="24h" rel="noopener noreferrer" target="_blank">gói data tính theo 24 giờ</a> hoặc chuyến đi dài hơn 30 ngày, hãy nhắn Zalo <strong>$($config.zalo_display)</strong> để shop tư vấn riêng.</p>
    </div>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="prose-card">
      <h2>Câu hỏi trọng tâm về eSIM $(Html-Escape $dest.name)</h2>
      $introHtml
      <p style="margin-bottom:0;">Xem thêm: <a href="../huong-dan-cai-dat-esim/">Hướng dẫn cài đặt eSIM</a> · <a href="../kiem-tra-esim/">Kiểm tra máy hỗ trợ</a> · <a href="../so-sanh-esim-va-sim-vat-ly/">eSIM hay SIM vật lý</a> · <a href="../so-sanh-esim-va-roaming/">eSIM hay Roaming</a> · <a href="../so-sanh-esim-va-wifi-di-dong/">eSIM hay Wi-Fi di động</a> · <a href="../hoi-dap/">Hỏi đáp</a>.</p>
    </div>
  </div>
</section>

<section class="section section--alt">
  <div class="container">
    <div class="section-head">
      <h2>Hỏi đáp về eSIM $(Html-Escape $dest.name)</h2>
    </div>
    <div class="faq-list">
      $destFaqHtml
    </div>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="section-head">
      <h2>Điểm đến khác bạn có thể quan tâm</h2>
    </div>
    <div class="dest-grid">
      $relatedHtml
    </div>
  </div>
</section>
"@

    $offerLd = ([ordered]@{
        "@context" = "https://schema.org"
        "@type" = "Product"
        name = "eSIM du lịch $($dest.name) – eSIM Lingling"
        description = "eSIM du lịch $($dest.name) 1 đến 30 ngày, giao mã QR trong 15 phút qua Zalo $($config.zalo_display)."
        brand = [ordered]@{ "@type" = "Brand"; name = "eSIM Lingling" }
        offers = [ordered]@{
            "@type" = "AggregateOffer"
            priceCurrency = "VND"
            lowPrice = $minPrice
            highPrice = $maxPrice
            offerCount = $allPrices.Count
            availability = "https://schema.org/InStock"
            url = "$($config.site_url)/esim-$slug/"
        }
    } | ConvertTo-Json -Depth 6 -Compress)

    $bcLd = Build-BreadcrumbLd @(
        @{ name = "Trang chủ"; url = "$($config.site_url)/" },
        @{ name = "eSIM $($dest.name)"; url = "$($config.site_url)/esim-$slug/" }
    )
    $destFaqLd = Build-FaqLd $editorial.faqs

    $destTitle = "eSIM $($dest.name) giá rẻ từ $minStr | eSIM Lingling"
    $destDesc = "Mua eSIM du lịch $($dest.name) từ $minStr (1–30 ngày). Giao mã QR trong 15 phút qua Zalo 0866.913.918, giữ SIM chính nhận OTP."
    $destJsonRaw = ($dest | ConvertTo-Json -Depth 10 -Compress)

    $destHtml = Render-Layout @{
        rel = "../"
        activeNav = "dest"
        title = $destTitle
        description = $destDesc
        canonical = "$($config.site_url)/esim-$slug/"
        jsonLd = @($orgJsonLd, $bcLd, $offerLd, $destFaqLd)
        body = $destBody
        includeModal = $true
        extraScripts = "<script type=`"application/json`" id=`"dest-data`">$destJsonRaw</script>"
    }
    Write-Utf8 (Join-Path $RepoRoot "esim-$slug\index.html") $destHtml
}

# =========================================================================
# 4. BUILD /huong-dan-cai-dat-esim/ (Synthesized cleanly from HDSD_Esim)
# =========================================================================
$guideFaqs = @(
    @{ q = "Tại sao màn hình báo 'Không thể hoàn tất thay đổi gói dữ liệu di động'?"; a = "Lỗi này thường xảy ra khi kết nối Wi-Fi lúc quét mã QR không ổn định. Hãy chuyển sang mạng Wi-Fi mạnh hơn và thử lại; nếu vẫn lỗi hãy nhắn Zalo 0866.913.918." },
    @{ q = "Tôi có thể quét mã QR eSIM sang điện thoại khác được không?"; a = "Không. Mỗi mã QR eSIM chỉ cài đặt và kích hoạt được một lần duy nhất trên một thiết bị." },
    @{ q = "Cách tìm mã ICCID trên iPhone để gửi shop hỗ trợ khi cần?"; a = "Trên iPhone, bạn vào Cài đặt > Cài đặt chung > Giới thiệu > kéo xuống mục ICCID." },
    @{ q = "Tôi có thể cài nhiều mã eSIM trên cùng một máy không?"; a = "Có, điện thoại hỗ trợ eSIM có thể lưu nhiều cấu hình eSIM (thường tới 8 eSIM tùy dòng máy), nhưng tại một thời điểm chỉ bật sử dụng một eSIM du lịch." }
)
$guideFaqHtml = ""
foreach ($f in $guideFaqs) {
    $guideFaqHtml += "<details class=`"faq-item`"><summary>$(Html-Escape $f.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $f.a)</p></div></details>`n"
}

$guideBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">Hướng dẫn cài đặt eSIM</li>
      </ol>
    </nav>
    <h1>Hướng dẫn cài đặt eSIM trên iPhone và Android</h1>
    <p class="hero-sub">Chỉ cần 3 bước đơn giản khi có Wi-Fi ổn định. Nên cài sẵn trước ngày bay 1 ngày, tạm tắt eSIM và bật lại khi máy bay hạ cánh tại điểm đến.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="tabs-bar" role="tablist" aria-label="Chọn hệ điều hành điện thoại">
      <button type="button" class="tab-btn is-active" role="tab" data-os-tab="iphone" aria-selected="true">Hướng dẫn cho iPhone (iOS)</button>
      <button type="button" class="tab-btn" role="tab" data-os-tab="android" aria-selected="false">Hướng dẫn cho Android</button>
    </div>

    <div data-os-panel="iphone">
      <div class="steps-grid">
        <div class="step-card">
          <div class="step-num">1</div>
          <h3>Mở mục Thêm eSIM</h3>
          <p>Kết nối Wi-Fi ổn định. Vào <strong>Cài đặt &gt; Di động &gt; Thêm eSIM</strong> (hoặc <em>Thêm gói cước di động</em>). Chọn <strong>Sử dụng mã QR</strong>.</p>
          <img src="../assets/img/guide/iphone-step-1.svg" alt="eSIM Lingling hướng dẫn iPhone bước 1" width="320" height="220">
        </div>
        <div class="step-card">
          <div class="step-num">2</div>
          <h3>Quét mã QR từ email</h3>
          <p>Hướng camera vào mã QR nhận qua email (không quét bằng ứng dụng Camera thông thường). Bấm <strong>Tiếp tục / Đồng ý</strong> khi máy xác nhận gói cước, rồi đặt tên nhãn dễ nhớ (ví dụ: Du lịch).</p>
          <img src="../assets/img/guide/iphone-step-2.svg" alt="eSIM Lingling hướng dẫn iPhone bước 2" width="320" height="220" loading="lazy">
        </div>
        <div class="step-card">
          <div class="step-num">3</div>
          <h3>Bật mạng khi hạ cánh</h3>
          <p>Trước khi bay, tạm tắt đường dây eSIM vừa thêm. Khi tới nơi: bật eSIM, chọn eSIM cho mục <strong>Dữ liệu di động</strong>, bật <strong>4G/5G</strong> và bật <strong>Chuyển vùng dữ liệu (Data Roaming)</strong> cho riêng eSIM đó.</p>
          <img src="../assets/img/guide/iphone-step-3.svg" alt="eSIM Lingling hướng dẫn iPhone bước 3" width="320" height="220" loading="lazy">
        </div>
      </div>
    </div>

    <div data-os-panel="android" hidden>
      <div class="steps-grid">
        <div class="step-card">
          <div class="step-num">1</div>
          <h3>Mở mục Quản lý SIM</h3>
          <p>Kết nối Wi-Fi ổn định. Vào <strong>Cài đặt &gt; Kết nối &gt; Quản lý SIM &gt; Thêm eSIM</strong> (trên Google Pixel: <em>Mạng và Internet &gt; SIM &gt; Tải eSIM xuống</em>).</p>
          <img src="../assets/img/guide/android-step-1.svg" alt="eSIM Lingling hướng dẫn Android bước 1" width="320" height="220" loading="lazy">
        </div>
        <div class="step-card">
          <div class="step-num">2</div>
          <h3>Quét mã QR và xác nhận</h3>
          <p>Chọn <strong>Quét mã QR</strong>, hướng camera vào mã QR được gửi qua email rồi bấm <strong>Thêm / Xác nhận</strong> để tải cấu hình eSIM vào máy.</p>
          <img src="../assets/img/guide/android-step-2.svg" alt="eSIM Lingling hướng dẫn Android bước 2" width="320" height="220" loading="lazy">
        </div>
        <div class="step-card">
          <div class="step-num">3</div>
          <h3>Chọn eSIM làm Dữ liệu di động</h3>
          <p>Trước khi bay tạm tắt eSIM. Khi hạ cánh: bật eSIM, chọn eSIM làm <strong>Dữ liệu di động</strong> và bật <strong>Chuyển vùng dữ liệu (Data Roaming)</strong>, chờ 1–2 phút để tự bắt sóng.</p>
          <img src="../assets/img/guide/android-step-3.svg" alt="eSIM Lingling hướng dẫn Android bước 3" width="320" height="220" loading="lazy">
        </div>
      </div>
    </div>

    <div class="prose-card" style="margin-top:24px;">
      <h2>6 lưu ý quan trọng khi sử dụng eSIM</h2>
      <ul>
        <li><strong>Cần mạng ổn định khi cài:</strong> Quá trình quét và tải cấu hình eSIM cần Wi-Fi hoặc 4G ổn định để tránh bị gián đoạn.</li>
        <li><strong>Hiệu lực bắt đầu khi tới điểm đến:</strong> Số ngày của gói chỉ bắt đầu tính khi eSIM kích hoạt tại quốc gia sử dụng. Cài trước ở Việt Nam nhớ tạm tắt eSIM cho tới lúc hạ cánh.</li>
        <li><strong>Mã QR chỉ quét được 1 lần duy nhất:</strong> Tuyệt đối <strong>không xóa eSIM</strong> sau khi đã cài thành công, vì xóa rồi sẽ không quét lại được và không cài sang máy khác được.</li>
        <li><strong>Thời hạn kích hoạt mã QR:</strong> Tùy từng gói, mã QR có hạn kích hoạt trong 30, 90 hoặc 180 ngày kể từ ngày phát hành (ghi rõ trong email gửi mã).</li>
        <li><strong>Giữ SIM chính nhận OTP:</strong> Không cần tháo SIM vật lý Việt Nam; tắt Chuyển vùng dữ liệu trên SIM chính để tránh phát sinh cước roaming ngoài ý muốn.</li>
        <li><strong>Kiểm tra APN nếu chưa có mạng:</strong> Nếu đã bật eSIM và Chuyển vùng dữ liệu mà sau 2–3 phút vẫn chưa vào mạng, hãy kiểm tra mục APN theo hướng dẫn trong email hoặc nhắn ngay Zalo <strong>$($config.zalo_display)</strong> kèm mã <strong>ICCID</strong> (Cài đặt &gt; Chung &gt; Giới thiệu &gt; ICCID) để shop hỗ trợ ngay.</li>
      </ul>
      <div style="display:flex;flex-wrap:wrap;gap:12px;margin-top:16px;">
        <a class="btn btn-primary" href="../#diem-den">Chọn điểm đến &amp; đặt eSIM</a>
        <a class="btn btn-outline" href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank">Cần hỗ trợ cài đặt qua Zalo</a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Xử lý sự cố thường gặp khi cài eSIM</h2></div>
      <div class="faq-list">$guideFaqHtml</div>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "huong-dan-cai-dat-esim\index.html") (Render-Layout @{
    rel = "../"
    activeNav = "guide"
    title = "Hướng dẫn cài đặt eSIM iPhone & Android | eSIM Lingling"
    description = "Hướng dẫn 3 bước quét mã QR cài đặt eSIM du lịch cho iPhone và Android kèm lưu ý bật Chuyển vùng dữ liệu, giữ SIM chính nhận OTP."
    canonical = "$($config.site_url)/huong-dan-cai-dat-esim/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="Hướng dẫn cài đặt eSIM";url="$($config.site_url)/huong-dan-cai-dat-esim/"})), (Build-FaqLd $guideFaqs))
    body = $guideBody
    includeModal = $false
})

# =========================================================================
# 5. BUILD /kiem-tra-esim/
# =========================================================================
$checkBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">Kiểm tra điện thoại hỗ trợ eSIM</li>
      </ol>
    </nav>
    <h1>Kiểm tra điện thoại có hỗ trợ eSIM không?</h1>
    <p class="hero-sub">Chỉ mất 30 giây kiểm tra trực tiếp trên máy trước khi đặt mua để đảm bảo điện thoại của bạn cài được eSIM (bản quốc tế, không khóa mạng).</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="device-grid">
      <div class="prose-card">
        <h2>Cách 1: Bấm mã *#06# (Nhanh nhất)</h2>
        <ol>
          <li>Mở ứng dụng <strong>Điện thoại (Gọi điện)</strong>.</li>
          <li>Bấm chính xác cú pháp <strong>*#06#</strong> (không cần bấm nút gọi).</li>
          <li>Nếu màn hình hiện dòng <strong>EID</strong> (mã 32 chữ số) → Máy có phần cứng hỗ trợ eSIM.</li>
        </ol>
        <p class="callout callout--warn" style="margin-bottom:0;"><strong>Lưu ý quan trọng:</strong> Điện thoại bản khóa mạng (Lock) dù có EID vẫn không cài được eSIM du lịch. Hãy đảm bảo máy đã mở khóa mạng (Quốc tế).</p>
      </div>

      <div class="prose-card">
        <h2>Cách 2: Kiểm tra trong Cài đặt</h2>
        <h3>Trên iPhone</h3>
        <p>Vào <strong>Cài đặt &gt; Di động</strong>. Nếu thấy mục <strong>Thêm eSIM</strong> hoặc <strong>Thêm gói cước di động</strong> là máy hỗ trợ eSIM. (Kiểm tra khóa mạng tại <em>Cài đặt &gt; Chung &gt; Giới thiệu &gt; Khóa nhà cung cấp: Không giới hạn SIM</em>.)</p>
        <h3>Trên Android (Samsung, Pixel, Xiaomi...)</h3>
        <p>Vào <strong>Cài đặt &gt; Kết nối &gt; Quản lý SIM</strong> (hoặc <em>Mạng &amp; Internet &gt; SIM</em>). Nếu có nút <strong>Thêm eSIM</strong> là máy hỗ trợ.</p>
      </div>
    </div>

    <div class="prose-card" style="margin-top:20px;">
      <h2>Nhóm dòng máy thường hỗ trợ eSIM (tham khảo)</h2>
      <p style="color:var(--muted);font-size:0.9375rem;">Một số phiên bản máy bán tại Trung Quốc đại lục, Hồng Kông hoặc bản khóa mạng có thể không hỗ trợ eSIM. Vui lòng luôn kiểm tra lại bằng Cách 1 hoặc Cách 2 trên chính máy bạn đang cầm.</p>
      <ul>
        <li><strong>iPhone:</strong> Từ iPhone XS, XS Max, XR trở lên (iPhone 11, 12, 13, 14, 15, 16 series, SE 2020/2022) — bản quốc tế (ngoại trừ một số máy 2 SIM vật lý thị trường Trung Quốc/Hồng Kông).</li>
        <li><strong>Samsung:</strong> Các dòng cao cấp như Galaxy S20/S21/S22/S23/S24/S25 series, Galaxy Z Fold / Z Flip series, Note 20 Ultra (tùy phiên bản thị trường).</li>
        <li><strong>Google Pixel:</strong> Pixel 4 trở lên (bản quốc tế).</li>
        <li><strong>Các hãng khác (Xiaomi, Oppo, Sony, Huawei...):</strong> Chỉ một số mẫu đời mới hỗ trợ eSIM tùy phiên bản khu vực.</li>
      </ul>
      <div style="display:flex;flex-wrap:wrap;gap:12px;margin-top:16px;">
        <a class="btn btn-primary" href="../#diem-den">Máy hỗ trợ rồi, chọn eSIM ở đây</a>
        <a class="btn btn-outline" href="$($config.zalo_url)" data-zalo-consult="1" data-zalo-msg="Chào eSIM Lingling 👋 Nhờ shop kiểm tra giúp dòng máy của mình có dùng được eSIM không ạ." rel="noopener noreferrer" target="_blank">Nhờ shop kiểm tra giúp qua Zalo</a>
      </div>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "kiem-tra-esim\index.html") (Render-Layout @{
    rel = "../"
    activeNav = "guide"
    title = "Kiểm tra điện thoại có hỗ trợ eSIM không | eSIM Lingling"
    description = "2 cách kiểm tra điện thoại iPhone và Android có hỗ trợ eSIM chỉ trong 30 giây bằng cú pháp *#06# (EID) và mục Cài đặt."
    canonical = "$($config.site_url)/kiem-tra-esim/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="Kiểm tra eSIM";url="$($config.site_url)/kiem-tra-esim/"})))
    body = $checkBody
    includeModal = $false
})

# =========================================================================
# 6. BUILD /chinh-sach/
# =========================================================================
$policyBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">Chính sách</li>
      </ol>
    </nav>
    <h1>Chính sách giao hàng, hoàn tiền và bảo mật</h1>
    <p class="hero-sub">Cam kết minh bạch, rõ ràng từ eSIM Lingling – SIM Du Lịch Quốc Tế.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="prose-card">
      <h2>1. Chính sách giao mã QR eSIM</h2>
      <p>Nhận mã QR eSIM qua email trong <strong>5–15 phút</strong> sau khi nhận được tiền (<strong>8:00 – 22:00 hằng ngày</strong>), hỗ trợ chậm hơn ngoài khung giờ.</p>
      <p>Mã QR và hướng dẫn cài đặt sẽ được gửi qua Zalo <strong>$($config.zalo_display)</strong> (hoặc email nếu bạn điền khi đặt hàng).</p>

      <h2>2. Chính sách hoàn tiền</h2>
      <p><strong>Hoàn tiền 100% trong 3 ngày</strong> nếu bạn chưa quét mã QR eSIM.</p>
      <p>eSIM đã quét hoặc đã cài đặt thì không hoàn tiền, trừ khi lỗi do nhà cung cấp. Vui lòng <a href="../kiem-tra-esim/">kiểm tra điện thoại hỗ trợ eSIM</a> trước khi đặt mua.</p>

      <h2>3. Lưu ý an toàn thanh toán</h2>
      <div class="callout callout--warn">
        <strong>Cảnh báo lừa đảo:</strong> Chỉ chuyển khoản theo thông tin do eSIM Lingling gửi trong Zalo <strong>$($config.zalo_display)</strong>. Website không thu tiền trực tuyến và không yêu cầu nhập thông tin thẻ hay mật khẩu ngân hàng.
      </div>

      <h2>4. Chính sách bảo mật</h2>
      <p>Website eSIM Lingling là trang web tĩnh, <strong>không yêu cầu đăng nhập</strong>, <strong>không thu tiền trực tuyến</strong> và <strong>không gửi hay lưu trữ dữ liệu cá nhân của bạn trên bất kỳ máy chủ nào</strong>.</p>
      <p>Thông tin bạn điền ở biểu mẫu đặt hàng chỉ dùng để soạn sẵn nội dung tin nhắn trên chính thiết bị của bạn để bạn tự sao chép và gửi sang Zalo <strong>$($config.zalo_display)</strong>. Trình duyệt chỉ có thể lưu tạm mã giới thiệu (nếu bạn truy cập từ liên kết giới thiệu) trong bộ nhớ cục bộ của máy bạn trong tối đa 30 ngày.</p>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "chinh-sach\index.html") (Render-Layout @{
    rel = "../"
    activeNav = ""
    title = "Chính sách giao hàng & hoàn tiền | eSIM Lingling"
    description = "Giao mã QR eSIM trong 15 phút (8:00–22:00), hoàn tiền 100% trong 3 ngày nếu chưa quét mã, cam kết không lưu dữ liệu cá nhân."
    canonical = "$($config.site_url)/chinh-sach/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="Chính sách";url="$($config.site_url)/chinh-sach/"})))
    body = $policyBody
    includeModal = $false
})

# =========================================================================
# 7. BUILD /hoi-dap/
# =========================================================================
$allFaqs = @(
    @{ q = "eSIM là gì?"; a = "eSIM là SIM điện tử tích hợp sẵn trong điện thoại. Bạn chỉ cần quét mã QR nhận qua email để cài gói dữ liệu du lịch mà không cần tháo lắp thẻ SIM vật lý." },
    @{ q = "Điện thoại nào dùng được eSIM?"; a = "Hầu hết iPhone từ XS/XR trở lên (bản quốc tế) và nhiều dòng Android (Samsung Galaxy S/Z, Google Pixel...) có hỗ trợ eSIM. Bạn hãy bấm *#06# kiểm tra có dòng EID hoặc xem mục Thêm eSIM trong phần Cài đặt trước khi mua." },
    @{ q = "Nên cài đặt eSIM vào lúc nào?"; a = "Bạn nên quét mã QR cài đặt khi đang có Wi-Fi ổn định (tốt nhất trước ngày bay 1 ngày), sau đó tạm tắt đường dây eSIM. Khi máy bay hạ cánh tới điểm đến, hãy bật eSIM và bật Chuyển vùng dữ liệu cho eSIM." },
    @{ q = "Dùng eSIM có giữ được số chính Việt Nam nhận OTP không?"; a = "Có. SIM vật lý Việt Nam của bạn vẫn nằm nguyên trong máy để nhận cuộc gọi và tin nhắn OTP ngân hàng bình thường. Bạn chỉ cần chọn eSIM du lịch cho phần Dữ liệu di động." },
    @{ q = "Hết data trong gói thì thế nào?"; a = "Với gói Data theo ngày, hết data trong ngày thì mất kết nối đến khi sang ngày mới (gợi ý kết hợp dùng Wi-Fi). Với gói Unlimited, sau phần dung lượng tốc độ cao sẽ duy trì ở mức tốc độ ghi rõ trong tên gói (như 5Mbps hoặc 10Mbps). Với gói Data tổng, hết dung lượng sẽ áp dụng đúng theo ghi chú của từng gói (còn chậm khoảng 128kbps hoặc ngừng kết nối)." },
    @{ q = "Chính sách hoàn tiền như thế nào?"; a = "Hoàn tiền 100% trong 3 ngày nếu bạn chưa quét mã QR eSIM. eSIM đã quét hoặc đã cài đặt vào thiết bị sẽ không thể hoàn tiền, trừ trường hợp lỗi do nhà cung cấp." },
    @{ q = "Sau khi thanh toán bao lâu tôi nhận được mã QR?"; a = "Nhận mã QR eSIM qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ." },
    @{ q = "Một mã QR eSIM có cài lại hoặc chuyển sang máy khác được không?"; a = "Không. Mã QR eSIM chỉ cài đặt và kích hoạt một lần duy nhất trên một thiết bị. Nếu xóa eSIM khỏi máy, mã QR đó không thể quét lại." },
    @{ q = "Tôi đi dài hơn 30 ngày hoặc cần gói tính theo 24 giờ thì sao?"; a = "Website hiển thị sẵn các gói theo ngày lịch từ 1 đến 30 ngày. Nếu bạn cần gói tính tròn 24 giờ hoặc lịch trình trên 30 ngày, hãy nhắn trực tiếp Zalo 0866.913.918 để được tư vấn riêng." }
)
$allFaqHtml = ""
foreach ($f in $allFaqs) {
    $allFaqHtml += "<details class=`"faq-item`"><summary>$(Html-Escape $f.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $f.a)</p></div></details>`n"
}

$faqBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">Hỏi đáp</li>
      </ol>
    </nav>
    <h1>Hỏi đáp thường gặp về eSIM du lịch</h1>
    <p class="hero-sub">Giải đáp ngắn gọn, dễ hiểu mọi thắc mắc trước và trong chuyến đi.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="faq-list">$allFaqHtml</div>
    <div class="callout callout--blue" style="margin-top:24px;">
      Còn câu hỏi khác hoặc cần tư vấn nhanh cho lịch trình riêng? Nhắn ngay Zalo <a href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank"><strong>$($config.zalo_display)</strong></a> (8:00 – 22:00 hằng ngày).
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "hoi-dap\index.html") (Render-Layout @{
    rel = "../"
    activeNav = "faq"
    title = "Hỏi đáp thường gặp về eSIM du lịch | eSIM Lingling"
    description = "Giải đáp mọi câu hỏi về eSIM du lịch: cài khi nào, giữ số chính nhận OTP, hết data, hoàn tiền 100% và thời gian giao mã QR."
    canonical = "$($config.site_url)/hoi-dap/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="Hỏi đáp";url="$($config.site_url)/hoi-dap/"})), (Build-FaqLd $allFaqs))
    body = $faqBody
    includeModal = $false
})

# =========================================================================
# 8. BUILD /doi-tac/
# =========================================================================
$partnerBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">Chương trình đối tác</li>
      </ol>
    </nav>
    <h1>Chương trình đối tác &amp; giới thiệu eSIM Lingling</h1>
    <p class="hero-sub">Chia sẻ liên kết giới thiệu cá nhân hóa, không cần nhập hàng hay quản lý kỹ thuật — hoa hồng minh bạch trên từng đơn thành công.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="prose-card">
      <h2>Mức hoa hồng đề xuất</h2>
      <ul>
        <li><strong>Người giới thiệu / KOC / Travel Blogger:</strong> <strong>5%</strong> trên giá bán lẻ mỗi đơn hàng hợp lệ.</li>
        <li><strong>Đại lý tour du lịch, dịch vụ visa, vé máy bay:</strong> <strong>7% – 8%</strong> trên giá bán lẻ mỗi đơn hàng hợp lệ.</li>
      </ul>
      <h2>Cách hoạt động đơn giản</h2>
      <ol>
        <li>Nhắn Zalo <strong>$($config.zalo_display)</strong> để nhận mã giới thiệu riêng (ví dụ: <code>?ref=TENBAN</code>).</li>
        <li>Chia sẻ đường dẫn <code>https://esimlingling.github.io/?ref=MA</code> (hoặc bất kỳ trang điểm đến nào kèm <code>?ref=MA</code>).</li>
        <li>Khi khách bấm vào liên kết, mã giới thiệu tự động lưu trên trình duyệt của khách trong <strong>30 ngày</strong> và tự điền vào tin nhắn đặt hàng Zalo.</li>
      </ol>
      <h2>Điều kiện đối soát và chi trả</h2>
      <ul>
        <li>Hoa hồng tính trên các đơn đã thanh toán thành công và chi trả sau khi hết thời hạn 3 ngày hoàn tiền.</li>
        <li>Mức chi trả tối thiểu: <strong>200.000đ</strong>.</li>
        <li>Không áp dụng cho trường hợp tự giới thiệu đơn hàng cho chính mình.</li>
      </ul>
      <div style="margin-top:20px;">
        <a class="btn btn-primary" href="$($config.zalo_url)" data-zalo-consult="1" data-zalo-topic="partner" rel="noopener noreferrer" target="_blank">Nhắn Zalo đăng ký nhận mã giới thiệu</a>
      </div>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "doi-tac\index.html") (Render-Layout @{
    rel = "../"
    activeNav = ""
    title = "Chương trình đối tác & giới thiệu | eSIM Lingling"
    description = "Hợp tác giới thiệu eSIM du lịch cùng eSIM Lingling: chia sẻ link ?ref=MA đơn giản, nhận hoa hồng trên mỗi đơn thành công."
    canonical = "$($config.site_url)/doi-tac/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="Đối tác";url="$($config.site_url)/doi-tac/"})))
    body = $partnerBody
    includeModal = $false
})

# =========================================================================
# 8B. BUILD 3 DEDICATED SEO COMPARISON PAGES
# =========================================================================
$compareDestGridHtml = ""
foreach ($d in $visibleDests) {
    $compareDestGridHtml += @"
<a class="dest-card" href="../esim-$($d.slug)/">
  <div class="dest-card-top">
    <img class="flag-icon flag-icon--lg" src="../assets/img/flags/$($d.slug).svg" alt="$(Html-Escape $d.name)" width="32" height="24" loading="lazy">
    <span class="dest-name">eSIM $(Html-Escape $d.name)</span>
  </div>
  <div class="dest-price">từ $(Format-VND $d.min_price)</div>
</a>
"@
}

# --- Page A: /so-sanh-esim-va-sim-vat-ly/ ---
$cmpSimFaqs = @(
    @{ q = "eSIM hay SIM vật lý tốt hơn khi đi du lịch ngắn ngày?"; a = "Nếu điện thoại hỗ trợ eSIM (bản quốc tế), eSIM tiện hơn rõ rệt: nhận mã QR trong 5–15 phút, không cần chờ ship, không cần tháo SIM Việt Nam và vẫn nhận OTP ngân hàng bình thường. Nếu máy không hỗ trợ eSIM, bạn chọn SIM vật lý." },
    @{ q = "eSIM Lingling có bán cả SIM vật lý không?"; a = "Có. Ngay trên mỗi gói cước của website đều có ô tick 'Nhận SIM vật lý (giao tận nơi)' dành cho khách dùng máy chưa hỗ trợ eSIM hoặc thích lắp SIM rời." },
    @{ q = "Dùng eSIM có bị mất số điện thoại chính Việt Nam không?"; a = "Không. SIM vật lý Việt Nam vẫn nằm nguyên trong khay SIM để nhận SMS OTP và cuộc gọi, còn eSIM chạy song song cho dữ liệu di động." }
)
$cmpSimFaqHtml = ($cmpSimFaqs | ForEach-Object { "<details class=`"faq-item`"><summary>$(Html-Escape $_.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $_.a)</p></div></details>" }) -join "`n"

$cmpSimBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">So sánh eSIM hay SIM vật lý</li>
      </ol>
    </nav>
    <h1>eSIM hay SIM vật lý: Đi du lịch nên chọn loại nào?</h1>
    <p class="hero-sub">So sánh nhanh ưu nhược điểm giữa eSIM và SIM vật lý để chọn đúng giải pháp gọn nhẹ, tiết kiệm và giữ được SIM chính nhận OTP ngân hàng.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="prose-card">
      <h2>Bảng so sánh eSIM và SIM vật lý du lịch</h2>
      <p class="table-scroll-hint" aria-hidden="true">← Vuốt ngang bảng để xem đầy đủ →</p>
      <div class="table-scroll">
        <table class="compare-table">
          <thead>
            <tr>
              <th scope="col">Tiêu chí</th>
              <th scope="col">eSIM du lịch</th>
              <th scope="col">SIM vật lý du lịch</th>
            </tr>
          </thead>
          <tbody>
            <tr><td><strong>Thời gian nhận</strong></td><td>Nhận mã QR trong 5–15 phút (8:00 – 22:00 hằng ngày). Đặt sát giờ bay vẫn kịp.</td><td>Cần thời gian giao tận nơi hoặc mua tại sân bay.</td></tr>
            <tr><td><strong>Cách cài đặt</strong></td><td>Quét mã QR trong Cài đặt khi có Wi-Fi, không cần que chọc SIM.</td><td>Phải tháo khay SIM, thay thẻ SIM vật lý.</td></tr>
            <tr><td><strong>Giữ SIM chính nhận OTP</strong></td><td>Giữ nguyên SIM Việt Nam trong máy để nhận OTP ngân hàng bình thường.</td><td>Nếu máy chỉ có 1 khe SIM vật lý, phải tháo SIM chính ra (dễ mất SIM, không nhận được OTP).</td></tr>
            <tr><td><strong>Tương thích điện thoại</strong></td><td>Cần máy bản quốc tế có hỗ trợ eSIM (<a href="../kiem-tra-esim/">kiểm tra *#06# trong 30 giây</a>).</td><td>Dùng được cho hầu hết mọi điện thoại bản quốc tế.</td></tr>
            <tr><td><strong>Chuyển sang máy khác</strong></td><td>Mỗi mã QR chỉ quét và cài 1 lần trên 1 máy.</td><td>Có thể tháo thẻ SIM sang máy khác.</td></tr>
            <tr><td><strong>Hoàn tiền khi đổi kế hoạch</strong></td><td>Hoàn 100% trong 3 ngày nếu chưa quét mã QR.</td><td>Liên hệ trực tiếp Zalo 0866.913.918.</td></tr>
          </tbody>
        </table>
      </div>

      <h3>Khi nào bạn nên chọn eSIM?</h3>
      <ul>
        <li>Điện thoại có hỗ trợ eSIM (bản quốc tế không khóa mạng).</li>
        <li>Muốn giữ nguyên SIM Việt Nam trong máy để nhận tin nhắn OTP ngân hàng và liên lạc quan trọng.</li>
        <li>Cần nhận nhanh trong 5–15 phút, cài sẵn ở nhà trước khi ra sân bay.</li>
      </ul>

      <h3>Khi nào bạn nên chọn SIM vật lý?</h3>
      <ul>
        <li>Điện thoại chưa hỗ trợ eSIM hoặc máy phiên bản 2 SIM vật lý không có mục Thêm eSIM.</li>
        <li>Bạn muốn dễ dàng tháo SIM chuyển qua lại giữa nhiều máy (ví dụ lắp vào máy phụ hoặc bộ phát).</li>
        <li>Tại eSIM Lingling, bạn vẫn có thể chọn gói ngay trên web rồi tick ô <strong>Nhận SIM vật lý</strong> để shop giao tận nơi.</li>
      </ul>

      <div style="display:flex;flex-wrap:wrap;gap:12px;margin-top:16px;">
        <a class="btn btn-primary" href="../kiem-tra-esim/">Kiểm tra máy có hỗ trợ eSIM không</a>
        <a class="btn btn-outline" href="../huong-dan-cai-dat-esim/">Xem hướng dẫn cài đặt eSIM 3 bước</a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Câu hỏi thường gặp</h2></div>
      <div class="faq-list">$cmpSimFaqHtml</div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Xem thêm các bài so sánh khác</h2></div>
      <div class="compare-links-grid">
        <a class="compare-link-card" href="../so-sanh-esim-va-roaming/"><strong>eSIM hay Roaming nhà mạng?</strong><span>So sánh chi phí trọn gói và cách tránh phát sinh cước chuyển vùng.</span></a>
        <a class="compare-link-card" href="../so-sanh-esim-va-wifi-di-dong/"><strong>eSIM hay Wi-Fi di động?</strong><span>So sánh gọn nhẹ, pin, đặt cọc thiết bị và đi nhóm.</span></a>
        <a class="compare-link-card" href="../huong-dan-cai-dat-esim/"><strong>Hướng dẫn cài đặt eSIM</strong><span>3 bước cài đặt cho iPhone &amp; Android kèm lưu ý quan trọng.</span></a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Chọn điểm đến để xem bảng giá chi tiết</h2></div>
      <div class="dest-grid">$compareDestGridHtml</div>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "so-sanh-esim-va-sim-vat-ly\index.html") (Render-Layout @{
    rel = "../"
    activeNav = "guide"
    title = "eSIM hay SIM vật lý? So sánh chi tiết | eSIM Lingling"
    description = "So sánh eSIM và SIM vật lý du lịch: thời gian nhận 5–15 phút, giữ SIM chính nhận OTP, tương thích máy và gợi ý chọn loại phù hợp."
    canonical = "$($config.site_url)/so-sanh-esim-va-sim-vat-ly/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="So sánh eSIM và SIM vật lý";url="$($config.site_url)/so-sanh-esim-va-sim-vat-ly/"})), (Build-FaqLd $cmpSimFaqs))
    body = $cmpSimBody
    includeModal = $false
})

# --- Page B: /so-sanh-esim-va-roaming/ ---
$cmpRoamFaqs = @(
    @{ q = "Dùng eSIM du lịch có bị nhà mạng Việt Nam tính cước Roaming không?"; a = "Không, nếu bạn chọn eSIM làm đường dây Dữ liệu di động, bật Chuyển vùng dữ liệu (Data Roaming) cho riêng eSIM và tắt Chuyển vùng dữ liệu trên SIM chính Việt Nam." },
    @{ q = "Tại sao nhiều người chọn eSIM du lịch thay vì bật Roaming?"; a = "eSIM du lịch trả trước trọn gói rõ ràng ngay từ đầu (từ 23.000đ, chọn chính xác 1–30 ngày, có cả gói Unlimited), không lo phát sinh cước ngoài ý muốn khi dùng quá dung lượng." },
    @{ q = "Đi Trung Quốc dùng eSIM hay Roaming tiện hơn?"; a = "eSIM Trung Quốc tại eSIM Lingling truy cập trực tiếp được Google, Facebook, Zalo không cần VPN (và có riêng vùng dùng được TikTok), giá trọn gói minh bạch theo ngày." }
)
$cmpRoamFaqHtml = ($cmpRoamFaqs | ForEach-Object { "<details class=`"faq-item`"><summary>$(Html-Escape $_.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $_.a)</p></div></details>" }) -join "`n"

$cmpRoamBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">So sánh eSIM hay Roaming</li>
      </ol>
    </nav>
    <h1>eSIM hay Roaming nhà mạng: Đi nước ngoài nên chọn cách nào?</h1>
    <p class="hero-sub">So sánh rõ ràng giữa eSIM du lịch trả trước và chuyển vùng quốc tế (Roaming) để bạn chọn cách giữ liên lạc chủ động, không lo phát sinh chi phí bất ngờ.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="prose-card">
      <h2>Bảng so sánh eSIM du lịch và Roaming nhà mạng</h2>
      <p class="table-scroll-hint" aria-hidden="true">← Vuốt ngang bảng để xem đầy đủ →</p>
      <div class="table-scroll">
        <table class="compare-table">
          <thead>
            <tr>
              <th scope="col">Tiêu chí</th>
              <th scope="col">eSIM du lịch (eSIM Lingling)</th>
              <th scope="col">Roaming nhà mạng Việt Nam</th>
            </tr>
          </thead>
          <tbody>
            <tr><td><strong>Kiểm soát chi phí</strong></td><td>Trả trước trọn gói 1 lần (từ 23.000đ), không bao giờ phát sinh cước vượt gói.</td><td>Dễ phát sinh cước cao nếu quên đăng ký gói hoặc hết dung lượng gói roaming.</td></tr>
            <tr><td><strong>Linh hoạt số ngày &amp; data</strong></td><td>Chọn lẻ 1–30 ngày; đủ Data theo ngày, Data tổng và gói Unlimited.</td><td>Thường cố định theo một số ít gói cước có sẵn của từng nhà mạng.</td></tr>
            <tr><td><strong>Giữ số chính nhận OTP</strong></td><td>Giữ nguyên SIM Việt Nam nhận SMS OTP; tắt Data Roaming trên SIM chính để an toàn.</td><td>Giữ nguyên số chính nghe gọi và nhắn tin trực tiếp.</td></tr>
            <tr><td><strong>Đi nhiều nước liên tuyến</strong></td><td>Có sẵn gói liên vùng (Singapore + Malaysia + Thái Lan, Mỹ + Canada, Trung Quốc + HK + Macao...).</td><td>Phụ thuộc phạm vi từng gói roaming của nhà mạng.</td></tr>
            <tr><td><strong>Thao tác cài đặt</strong></td><td>Quét mã QR trong 2–3 phút, nhận mã trong 5–15 phút (8:00 – 22:00).</td><td>Đăng ký qua SMS hoặc ứng dụng nhà mạng.</td></tr>
          </tbody>
        </table>
      </div>

      <h3>Khi nào nên chọn eSIM du lịch?</h3>
      <ul>
        <li>Bạn chủ yếu cần data 4G/5G mạnh để tra bản đồ, gọi xe, nhắn tin Zalo/WhatsApp, lướt mạng xã hội và làm việc online.</li>
        <li>Muốn biết trước chính xác tổng chi phí chuyến đi và chắc chắn không bị trừ tiền ngoài ý muốn.</li>
        <li>Đi Trung Quốc cần vào trực tiếp Google, Facebook, Zalo (không cần VPN) hoặc cần gói dùng được TikTok.</li>
      </ul>

      <h3>Khi nào cần bật Roaming nhà mạng?</h3>
      <ul>
        <li>Bạn bắt buộc phải nghe/gọi thoại truyền thống trực tiếp bằng số di động Việt Nam rất nhiều trong chuyến đi (tuy nhiên vẫn có thể kết hợp: bật Roaming thoại/SMS trên SIM chính, còn toàn bộ dữ liệu di động dùng eSIM du lịch để tiết kiệm).</li>
      </ul>

      <div style="display:flex;flex-wrap:wrap;gap:12px;margin-top:16px;">
        <a class="btn btn-primary" href="../#diem-den">Xem bảng giá eSIM theo từng nước</a>
        <a class="btn btn-outline" href="../huong-dan-cai-dat-esim/">Cách cài eSIM không phát sinh cước SIM chính</a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Câu hỏi thường gặp</h2></div>
      <div class="faq-list">$cmpRoamFaqHtml</div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Xem thêm các bài so sánh khác</h2></div>
      <div class="compare-links-grid">
        <a class="compare-link-card" href="../so-sanh-esim-va-sim-vat-ly/"><strong>eSIM hay SIM vật lý?</strong><span>So sánh thời gian nhận, cách cài đặt và giữ SIM chính.</span></a>
        <a class="compare-link-card" href="../so-sanh-esim-va-wifi-di-dong/"><strong>eSIM hay Wi-Fi di động?</strong><span>So sánh sự gọn nhẹ, sạc pin và chia sẻ nhóm.</span></a>
        <a class="compare-link-card" href="../chinh-sach/"><strong>Chính sách giao hàng &amp; hoàn tiền</strong><span>Hoàn 100% trong 3 ngày nếu chưa quét mã QR.</span></a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Chọn điểm đến để xem bảng giá chi tiết</h2></div>
      <div class="dest-grid">$compareDestGridHtml</div>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "so-sanh-esim-va-roaming\index.html") (Render-Layout @{
    rel = "../"
    activeNav = "guide"
    title = "eSIM hay Roaming nhà mạng? So sánh 2026 | eSIM Lingling"
    description = "So sánh eSIM du lịch và Roaming chuyển vùng quốc tế: kiểm soát chi phí trọn gói từ 23.000đ, giữ SIM chính nhận OTP không sợ cước phát sinh."
    canonical = "$($config.site_url)/so-sanh-esim-va-roaming/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="So sánh eSIM và Roaming";url="$($config.site_url)/so-sanh-esim-va-roaming/"})), (Build-FaqLd $cmpRoamFaqs))
    body = $cmpRoamBody
    includeModal = $false
})

# --- Page C: /so-sanh-esim-va-wifi-di-dong/ ---
$cmpWifiFaqs = @(
    @{ q = "Đi du lịch tự túc 1–2 người nên thuê cục phát Wi-Fi hay mua eSIM?"; a = "eSIM tiện hơn rất nhiều: không cần đặt cọc thiết bị, không phải mang thêm cục phát và sạc dự phòng mỗi ngày, đặc biệt khi tách nhau đi mua sắm mỗi người vẫn có mạng riêng." },
    @{ q = "Dùng eSIM có chia sẻ phát Wi-Fi (Hotspot) cho laptop hoặc người đi cùng được không?"; a = "Có thể dùng tính năng Điểm truy cập cá nhân (Personal Hotspot) trên điện thoại. Nếu hay phát Wi-Fi cho nhiều thiết bị, bạn nên chọn gói Data lớn hoặc nhóm gói Unlimited." },
    @{ q = "Đi nhóm đông 4–5 người thì sao?"; a = "Nếu cả nhóm đi sát nhau suốt ngày, cục phát Wi-Fi chia tiền ra cũng tiết kiệm; nhưng nếu có lúc tách nhóm tham quan hoặc mua sắm riêng, mỗi người một eSIM gói 1GB/ngày thường gọn và chủ động hơn hẳn." }
)
$cmpWifiFaqHtml = ($cmpWifiFaqs | ForEach-Object { "<details class=`"faq-item`"><summary>$(Html-Escape $_.q)</summary><div class=`"faq-body`"><p>$(Html-Escape $_.a)</p></div></details>" }) -join "`n"

$cmpWifiBody = @"
<section class="hero" style="padding-bottom:24px;">
  <div class="container">
    <nav aria-label="Đường dẫn">
      <ol class="breadcrumb">
        <li><a href="../">Trang chủ</a></li>
        <li aria-current="page">So sánh eSIM hay Wi-Fi di động</li>
      </ol>
    </nav>
    <h1>eSIM hay Wi-Fi di động (cục phát): Nên chọn loại nào?</h1>
    <p class="hero-sub">So sánh thực tế giữa cài eSIM trực tiếp vào điện thoại và thuê cục phát Wi-Fi du lịch theo các tiêu chí gọn nhẹ, chi phí, pin và tính chủ động.</p>
  </div>
</section>

<section class="section">
  <div class="container">
    <div class="prose-card">
      <h2>Bảng so sánh eSIM du lịch và cục phát Wi-Fi di động</h2>
      <p class="table-scroll-hint" aria-hidden="true">← Vuốt ngang bảng để xem đầy đủ →</p>
      <div class="table-scroll">
        <table class="compare-table">
          <thead>
            <tr>
              <th scope="col">Tiêu chí</th>
              <th scope="col">eSIM du lịch</th>
              <th scope="col">Wi-Fi di động (cục phát)</th>
            </tr>
          </thead>
          <tbody>
            <tr><td><strong>Gọn nhẹ &amp; pin</strong></td><td>Cài thẳng vào máy, không mang thêm thiết bị, không lo hết pin cục phát giữa ngày.</td><td>Phải luôn mang theo cục phát, cáp sạc và sạc mỗi tối.</td></tr>
            <tr><td><strong>Nhận &amp; trả thiết bị</strong></td><td>Nhận mã QR online trong 5–15 phút, không cần đặt cọc, không cần hoàn trả sau chuyến đi.</td><td>Phải nhận/trả tại sân bay hoặc gửi ship và thường cần đặt cọc thiết bị.</td></tr>
            <tr><td><strong>Khi tách đoàn mua sắm</strong></td><td>Mỗi người có mạng riêng hoàn toàn độc lập, dễ liên lạc Zalo tìm nhau.</td><td>Người đi xa cục phát sẽ mất mạng ngay lập tức.</td></tr>
            <tr><td><strong>Chia sẻ nhiều thiết bị</strong></td><td>Phát Hotspot từ điện thoại cho laptop hoặc bạn đồng hành khi cần.</td><td>Kết nối sẵn nhiều máy cùng lúc nếu luôn đi chung một chỗ.</td></tr>
            <tr><td><strong>Phù hợp nhất cho</strong></td><td>Khách đi 1–3 người, đi công tác, du lịch tự túc thích gọn nhẹ.</td><td>Gia đình hoặc nhóm đi sát nhau cả ngày và có nhiều máy không hỗ trợ eSIM.</td></tr>
          </tbody>
        </table>
      </div>

      <h3>Khi nào nên chọn eSIM thay vì thuê cục phát Wi-Fi?</h3>
      <ul>
        <li>Đi du lịch tự túc 1–3 người hoặc đi công tác cần di chuyển nhiều, không muốn mang thêm đồ sạc lỉnh kỉnh.</li>
        <li>Thường xuyên tách nhau khi đi trung tâm thương mại, chợ đêm hoặc ga tàu điện.</li>
        <li>Muốn đặt sát ngày bay (nhận mã QR trong 5–15 phút từ 8:00 – 22:00) và không phải lo thủ tục hoàn trả thiết bị lúc về.</li>
      </ul>

      <div style="display:flex;flex-wrap:wrap;gap:12px;margin-top:16px;">
        <a class="btn btn-primary" href="../#diem-den">Chọn điểm đến &amp; xem giá eSIM ngay</a>
        <a class="btn btn-outline" href="../kiem-tra-esim/">Kiểm tra máy hỗ trợ eSIM</a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Câu hỏi thường gặp</h2></div>
      <div class="faq-list">$cmpWifiFaqHtml</div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Xem thêm các bài so sánh khác</h2></div>
      <div class="compare-links-grid">
        <a class="compare-link-card" href="../so-sanh-esim-va-sim-vat-ly/"><strong>eSIM hay SIM vật lý?</strong><span>So sánh thời gian nhận, cách cài đặt và giữ SIM chính.</span></a>
        <a class="compare-link-card" href="../so-sanh-esim-va-roaming/"><strong>eSIM hay Roaming nhà mạng?</strong><span>So sánh chi phí trọn gói và cách tránh phát sinh cước.</span></a>
        <a class="compare-link-card" href="../hoi-dap/"><strong>Hỏi đáp thường gặp</strong><span>Giải đáp ngày lịch, hết data, hoàn tiền 100% trong 3 ngày.</span></a>
      </div>
    </div>

    <div style="margin-top:28px;">
      <div class="section-head"><h2>Chọn điểm đến để xem bảng giá chi tiết</h2></div>
      <div class="dest-grid">$compareDestGridHtml</div>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "so-sanh-esim-va-wifi-di-dong\index.html") (Render-Layout @{
    rel = "../"
    activeNav = "guide"
    title = "eSIM hay Wi-Fi di động (cục phát)? | eSIM Lingling"
    description = "So sánh eSIM du lịch và cục phát Wi-Fi di động: không cần đặt cọc hay sạc pin, tách đoàn vẫn có mạng và đặt online trong 5–15 phút."
    canonical = "$($config.site_url)/so-sanh-esim-va-wifi-di-dong/"
    jsonLd = @($orgJsonLd, (Build-BreadcrumbLd @(@{name="Trang chủ";url="$($config.site_url)/"}, @{name="So sánh eSIM và Wi-Fi di động";url="$($config.site_url)/so-sanh-esim-va-wifi-di-dong/"})), (Build-FaqLd $cmpWifiFaqs))
    body = $cmpWifiBody
    includeModal = $false
})

# =========================================================================
# 9. BUILD /404.html
# =========================================================================
$notFoundBody = @"
<section class="section">
  <div class="container" style="text-align:center;max-width:600px;">
    <h1 style="color:var(--blue);font-size:2.5rem;margin-bottom:8px;">404</h1>
    <p style="font-size:1.125rem;margin-bottom:24px;">Không tìm thấy trang bạn yêu cầu. Bạn có thể quay về trang chủ để chọn điểm đến hoặc nhắn Zalo để shop hỗ trợ ngay.</p>
    <div style="display:flex;flex-wrap:wrap;justify-content:center;gap:12px;">
      <a class="btn btn-primary" href="/">Về trang chủ</a>
      <a class="btn btn-outline" href="$($config.zalo_url)" data-zalo-consult="1" rel="noopener noreferrer" target="_blank">Nhắn Zalo $($config.zalo_display)</a>
    </div>
  </div>
</section>
"@

Write-Utf8 (Join-Path $RepoRoot "404.html") (Render-Layout @{
    rel = "/"
    activeNav = ""
    title = "Không tìm thấy trang | eSIM Lingling"
    description = "Trang bạn tìm không tồn tại. Quay lại trang chủ eSIM Lingling để chọn gói eSIM du lịch 100+ điểm đến."
    canonical = "$($config.site_url)/404.html"
    jsonLd = @($orgJsonLd)
    body = $notFoundBody
    includeModal = $false
})

# =========================================================================
# 10. GENERATE sitemap.xml, robots.txt, llms.txt
# =========================================================================
$todayIso = $config.generated_iso
$sitemapUrls = @(
    "$($config.site_url)/",
    "$($config.site_url)/huong-dan-cai-dat-esim/",
    "$($config.site_url)/kiem-tra-esim/",
    "$($config.site_url)/so-sanh-esim-va-sim-vat-ly/",
    "$($config.site_url)/so-sanh-esim-va-roaming/",
    "$($config.site_url)/so-sanh-esim-va-wifi-di-dong/",
    "$($config.site_url)/chinh-sach/",
    "$($config.site_url)/hoi-dap/",
    "$($config.site_url)/doi-tac/"
)
foreach ($d in $visibleDests) {
    $sitemapUrls += "$($config.site_url)/esim-$($d.slug)/"
}

$urlEntries = ($sitemapUrls | ForEach-Object {
    "  <url>`n    <loc>$_</loc>`n    <lastmod>$todayIso</lastmod>`n  </url>"
}) -join "`n"

$sitemapXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
$urlEntries
</urlset>
"@
Write-Utf8 (Join-Path $RepoRoot "sitemap.xml") $sitemapXml

$robotsTxt = @"
# Cho phép tất cả công cụ tìm kiếm và AI search bot lập chỉ mục nội dung công khai
User-agent: GPTBot
Allow: /

User-agent: OAI-SearchBot
Allow: /

User-agent: ChatGPT-User
Allow: /

User-agent: ClaudeBot
Allow: /

User-agent: PerplexityBot
Allow: /

User-agent: Google-Extended
Allow: /

User-agent: Applebot-Extended
Allow: /

User-agent: *
Allow: /

Sitemap: $($config.site_url)/sitemap.xml
"@
Write-Utf8 (Join-Path $RepoRoot "robots.txt") $robotsTxt

$llmsDestLines = ($visibleDests | ForEach-Object {
    "- [eSIM $($_.name)]($($config.site_url)/esim-$($_.slug)/): giá từ $(Format-VND $_.min_price) (các vùng: $($_.regions -join ', '))"
}) -join "`n"

$llmsTxt = @"
# eSIM Lingling – SIM Du Lịch Quốc Tế

> Hạ cánh là có mạng – Quét mã là vi vu. Website tĩnh trưng bày giá bán lẻ minh bạch các gói eSIM & SIM vật lý du lịch quốc tế 100+ điểm đến dành cho khách Việt Nam. Không cần đăng nhập, đặt trực tiếp qua Zalo / WhatsApp 0866.913.918.

## Thông tin chính
- Thương hiệu: eSIM Lingling – SIM Du Lịch Quốc Tế
- Website: $($config.site_url)/
- Liên hệ đặt hàng & tư vấn: Zalo $($config.zalo_display) ($($config.zalo_url)) | WhatsApp ($($config.whatsapp_url))
- Giờ hỗ trợ: 8:00 – 22:00 hằng ngày (hỗ trợ chậm hơn ngoài khung giờ)
- Cập nhật bảng giá: $($config.price_updated_display)
- Tiền tệ: VND (giá bán lẻ trọn gói)

## Dữ kiện cốt lõi (chính sách & quy tắc gói)
- **Hoàn tiền:** Hoàn tiền 100% trong 3 ngày nếu khách hàng chưa quét mã QR eSIM. eSIM đã quét hoặc đã cài đặt không hoàn tiền, trừ khi lỗi do nhà cung cấp.
- **Thời gian giao mã QR:** Nhận mã QR eSIM qua email/Zalo trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ.
- **Cách tính ngày:** "Ngày" là **ngày dương lịch (Natural day)**, tính từ lúc kích hoạt tại điểm đến đến 24h cùng ngày là hết 1 ngày. Khách cần gói tính tròn 24 giờ hoặc chuyến đi dài hơn 30 ngày nhắn Zalo $($config.zalo_display).
- **Gói Data theo ngày:** Hết hạn mức data trong ngày sẽ **mất kết nối hoàn toàn** cho đến khi sang ngày mới (gợi ý kết hợp dùng Wi-Fi). Khách cần dùng liên tục nên chọn nhóm gói Unlimited.
- **Giữ số chính:** Không cần tháo SIM vật lý Việt Nam, giữ nguyên số chính nhận SMS OTP ngân hàng. Có thêm tùy chọn **Nhận SIM vật lý** giao tận nơi cho máy không hỗ trợ eSIM.
- **eSIM Trung Quốc:** Dùng trực tiếp được **Google, Facebook, Zalo, WhatsApp** mà không cần cài VPN. Riêng nhu cầu **TikTok** chọn đúng vùng **Trung Quốc đại lục TikTok**; đi kèm Hồng Kông/Macao chọn vùng **Trung Quốc + Hồng Kông + Macao**.
- **An toàn thanh toán:** Chỉ chuyển khoản theo thông tin do eSIM Lingling gửi trong Zalo $($config.zalo_display).

## Danh sách trang điểm đến (có sẵn bảng giá 3, 5, 7, 10, 15, 30 ngày trong HTML tĩnh)
$llmsDestLines

*(Khách hàng cần điểm đến khác trong 100+ quốc gia như Châu Âu, Đông Nam Á đa quốc gia, Úc... hoặc gói 24h / >30 ngày vui lòng nhắn Zalo / WhatsApp $($config.zalo_display).)*

## Bài so sánh & tư vấn chọn gói
- [So sánh: eSIM hay SIM vật lý?]($($config.site_url)/so-sanh-esim-va-sim-vat-ly/)
- [So sánh: eSIM hay Roaming nhà mạng?]($($config.site_url)/so-sanh-esim-va-roaming/)
- [So sánh: eSIM hay Wi-Fi di động (cục phát)?]($($config.site_url)/so-sanh-esim-va-wifi-di-dong/)

## Trang hướng dẫn, kiểm tra máy & chính sách
- [Hướng dẫn cài đặt eSIM (iPhone & Android 3 bước)]($($config.site_url)/huong-dan-cai-dat-esim/)
- [Kiểm tra điện thoại hỗ trợ eSIM (*#06# & danh sách máy)]($($config.site_url)/kiem-tra-esim/)
- [Chính sách giao hàng, hoàn tiền & bảo mật]($($config.site_url)/chinh-sach/)
- [Hỏi đáp thường gặp]($($config.site_url)/hoi-dap/)
- [Chương trình đối tác & giới thiệu]($($config.site_url)/doi-tac/)
"@
Write-Utf8 (Join-Path $RepoRoot "llms.txt") $llmsTxt

Write-Output "BUILD SUCCESS: Generated $($visibleDests.Count) destination pages + 9 core/comparison pages + sitemap.xml, robots.txt, llms.txt."
