/* eSIM Lingling — Vanilla ES2020 Frontend
   Modules: referral, recommender (pure), finder (instant results), order (eSIM / physical SIM + qty), ui
   Zero external dependencies. Never uses innerHTML with user input.
*/
(function (global) {
  'use strict';

  const ZALO_PHONE = '0866913918';
  const ZALO_URL = 'https://zalo.me/' + ZALO_PHONE;
  const WHATSAPP_URL = 'https://wa.me/84866913918';
  const MAX_START_DATE_DAYS = 90;
  const REF_KEY = 'll_ref';
  const REF_TTL_MS = 30 * 24 * 60 * 60 * 1000;
  const ORDER_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';
  const DAILY_LIMIT_NOTE = 'Hết data trong ngày thì mất kết nối đến khi sang ngày mới. (Gợi ý kết hợp dùng Wi-Fi)';

  const DEST_KEYWORDS = {
    'nhat-ban': ['nhat', 'nhat ban', 'japan', 'jp', 'tokyo', 'osaka', 'kyoto'],
    'han-quoc': ['han', 'han quoc', 'korea', 'south korea', 'kr', 'seoul', 'busan', 'jeju'],
    'thai-lan': ['thai', 'thai lan', 'thailand', 'th', 'bangkok', 'phuket', 'chiang mai'],
    'trung-quoc': ['trung', 'trung quoc', 'china', 'cn', 'hong kong', 'macao', 'thuong hai', 'bac kinh', 'tiktok'],
    'singapore': ['sing', 'singapore', 'sg'],
    'malaysia': ['ma lai', 'malaysia', 'my', 'kuala lumpur'],
    'dai-loan': ['dai', 'dai loan', 'taiwan', 'tw', 'taipei', 'dai bac'],
    'my': ['my', 'hoa ky', 'usa', 'us', 'america', 'united states', 'canada', 'mexico'],
    'chau-au': ['chau au', 'europe', 'eu', 'phap', 'duc', 'y', 'thuy si', 'anh'],
    'dong-nam-a': ['dong nam a', 'asean', 'sea', 'southeast asia', 'indonesia']
  };

  /* ---------- Utilities ---------- */
  function stripAccents(str) {
    return String(str || '')
      .normalize('NFD')
      .replace(/[\u0300-\u036f]/g, '')
      .replace(/đ/g, 'd')
      .replace(/Đ/g, 'D')
      .toLowerCase()
      .trim();
  }

  function formatVND(amount) {
    const n = Math.round(Number(amount) || 0);
    return n.toString().replace(/\B(?=(\d{3})+(?!\d))/g, '.') + 'đ';
  }

  function isFileProtocol() {
    return Boolean(global.location && global.location.protocol === 'file:');
  }

  function getDateOffsetVN(daysAhead) {
    const now = new Date();
    const vnMs = now.getTime() + 7 * 60 * 60 * 1000 + (Number(daysAhead) || 0) * 24 * 60 * 60 * 1000;
    const d = new Date(vnMs);
    const yyyy = d.getUTCFullYear();
    const mm = String(d.getUTCMonth() + 1).padStart(2, '0');
    const dd = String(d.getUTCDate()).padStart(2, '0');
    return { yyyy, mm, dd, iso: `${yyyy}-${mm}-${dd}`, mmdd: `${mm}${dd}` };
  }

  function getTodayVN() {
    return getDateOffsetVN(0);
  }

  function formatDateVN(iso) {
    const m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(iso || ''));
    return m ? `${m[3]}/${m[2]}/${m[1]}` : String(iso || '');
  }

  /* ---------- Module: referral ---------- */
  const referral = {
    captureFromUrl() {
      try {
        const params = new URLSearchParams(global.location ? global.location.search : '');
        const raw = params.get('ref');
        if (raw && /^[A-Za-z0-9_-]{3,20}$/.test(raw)) {
          const payload = { code: raw.toUpperCase(), savedAt: Date.now() };
          global.localStorage.setItem(REF_KEY, JSON.stringify(payload));
        }
      } catch (_) {
        // Ignore storage errors
      }
    },
    getCode() {
      try {
        const raw = global.localStorage.getItem(REF_KEY);
        if (!raw) return '';
        const parsed = JSON.parse(raw);
        if (!parsed || !parsed.code || !parsed.savedAt) return '';
        if (Date.now() - parsed.savedAt > REF_TTL_MS) {
          global.localStorage.removeItem(REF_KEY);
          return '';
        }
        return /^[A-Z0-9_-]{3,20}$/.test(parsed.code) ? parsed.code : '';
      } catch (_) {
        return '';
      }
    }
  };

  /* ---------- Module: recommender (Pure functions) ---------- */
  function parseDataGB(label) {
    const text = String(label || '');
    const match = /(\d+(?:[.,]\d+)?)\s*(GB|MB)(?!ps)\b/i.exec(text);
    if (!match) return null;
    const num = parseFloat(match[1].replace(',', '.'));
    if (!Number.isFinite(num) || num <= 0) return null;
    return match[2].toUpperCase() === 'MB' ? num / 1000 : num;
  }

  function getNeedPerDay(useLevel) {
    if (useLevel === 'it') return 0.5;
    if (useLevel === 'nhieu') return 2;
    return 1;
  }

  function getPlanPriceForDays(plan, days) {
    const d = Math.floor(Number(days));
    if (!plan || !plan.prices || !Array.isArray(plan.days) || d < 1 || d > 30) {
      return null;
    }
    const key = String(d);
    if (Object.prototype.hasOwnProperty.call(plan.prices, key)) {
      return { price: Number(plan.prices[key]), effectiveDays: d };
    }
    const sorted = plan.days.slice().sort((a, b) => a - b);
    for (let i = 0; i < sorted.length; i++) {
      if (sorted[i] > d) {
        const k = String(sorted[i]);
        if (Object.prototype.hasOwnProperty.call(plan.prices, k)) {
          return { price: Number(plan.prices[k]), effectiveDays: sorted[i] };
        }
      }
    }
    return null;
  }

  function getEffectiveDailyCapacity(plan, days) {
    if (!plan) return 0;
    if (plan.family === 'Unlimited') {
      const hs = parseDataGB(plan.label);
      return hs !== null ? Math.max(hs, 100) : Infinity;
    }
    const gb = parseDataGB(plan.label);
    if (gb === null) return 0;
    if (plan.family === 'Theo ngày') return gb;
    if (plan.family === 'Data tổng') return gb / Math.max(1, days);
    return 0;
  }

  function getUsageExplanation(plan, useLevel) {
    if (plan.family === 'Unlimited') {
      return 'Thoải mái lướt web, bản đồ, mạng xã hội và gọi video cả chuyến không lo hết data.';
    }
    if (useLevel === 'it') {
      return 'Đủ gọn cho tra bản đồ, nhắn tin Zalo và đặt xe hằng ngày.';
    }
    if (useLevel === 'nhieu') {
      return 'Đủ rộng cho xem video, làm việc từ xa và chia sẻ phát Wi-Fi.';
    }
    return 'Đủ cho bản đồ, nhắn tin, lướt mạng xã hội và gọi video hằng ngày.';
  }

  function getPostLimitNote(plan) {
    const raw = (plan.note || '').trim();
    if (raw) {
      if (raw.includes('Hết data trong ngày thì mất kết nối đến khi sang ngày mới') && !raw.includes('Wi-Fi')) {
        return DAILY_LIMIT_NOTE;
      }
      return raw;
    }
    if (plan.family === 'Theo ngày') {
      return DAILY_LIMIT_NOTE;
    }
    if (plan.family === 'Unlimited') {
      return 'Không bị ngắt kết nối trong suốt thời hạn gói.';
    }
    return 'Dùng chung tổng dung lượng cho cả chuyến đi.';
  }

  function recommendPlans(region, days, useLevel) {
    const d = Math.floor(Number(days));
    const use = useLevel === 'it' || useLevel === 'nhieu' ? useLevel : 'vua';

    if (!Number.isFinite(d) || d < 1) {
      return { cards: [], overMaxDays: false, noExactEnough: false, message: 'Vui lòng chọn từ 1 đến 30 ngày.' };
    }
    if (d > 30) {
      return {
        cards: [],
        overMaxDays: true,
        noExactEnough: false,
        message: 'Chuyến đi dài? Nhắn Zalo để được báo giá riêng.'
      };
    }
    if (!region || !Array.isArray(region.plans) || region.plans.length === 0) {
      return {
        cards: [],
        overMaxDays: false,
        noExactEnough: true,
        message: 'Nhắn Zalo để được tư vấn gói phù hợp.'
      };
    }

    const need = getNeedPerDay(use);
    const candidates = [];

    for (let i = 0; i < region.plans.length; i++) {
      const plan = region.plans[i];
      const pricing = getPlanPriceForDays(plan, d);
      if (!pricing) continue;
      const gb = parseDataGB(plan.label);
      let enough = false;
      let enough15 = false;

      if (plan.family === 'Unlimited') {
        enough = true;
        enough15 = true;
      } else if (plan.family === 'Theo ngày' && gb !== null) {
        enough = gb >= need;
        enough15 = gb >= 1.5 * need;
      } else if (plan.family === 'Data tổng' && gb !== null) {
        enough = gb >= need * d;
        enough15 = gb >= 1.5 * need * d;
      }

      candidates.push({
        plan,
        price: pricing.price,
        effectiveDays: pricing.effectiveDays,
        pricePerDay: Math.round(pricing.price / d),
        gb,
        dailyCap: getEffectiveDailyCapacity(plan, d),
        enough,
        enough15
      });
    }

    if (candidates.length === 0) {
      return {
        cards: [],
        overMaxDays: false,
        noExactEnough: true,
        message: 'Chưa có gói cho số ngày này. Nhắn Zalo để được tư vấn.'
      };
    }

    const byPriceAsc = (a, b) => a.price - b.price || b.dailyCap - a.dailyCap;
    const eligible = candidates.filter((c) => c.enough);

    if (eligible.length === 0) {
      const sortedCap = candidates.slice().sort((a, b) => b.dailyCap - a.dailyCap || a.price - b.price);
      const best = sortedCap[0];
      return {
        cards: [
          {
            tier: 'Gợi ý lớn nhất',
            tierKey: 'fallback',
            plan: best.plan,
            price: best.price,
            effectiveDays: best.effectiveDays,
            requestedDays: d,
            pricePerDay: best.pricePerDay,
            explanation: getUsageExplanation(best.plan, use),
            note: getPostLimitNote(best.plan),
            fallbackZalo: true
          }
        ],
        overMaxDays: false,
        noExactEnough: true,
        message: 'Chưa có gói đủ mức dùng này. Xem gói dung lượng lớn nhất bên dưới hoặc nhắn Zalo để được tư vấn.'
      };
    }

    const pickedIds = new Set();
    const cards = [];

    const nonUnlEligible = eligible.filter((c) => c.plan.family !== 'Unlimited').sort(byPriceAsc);
    const card1Pool = nonUnlEligible.length > 0 ? nonUnlEligible : eligible.slice().sort(byPriceAsc);
    const card1 = card1Pool[0];
    if (card1) {
      pickedIds.add(card1.plan.id);
      cards.push({
        tier: 'Tiết kiệm',
        tierKey: 'tiet-kiem',
        plan: card1.plan,
        price: card1.price,
        effectiveDays: card1.effectiveDays,
        requestedDays: d,
        pricePerDay: card1.pricePerDay,
        explanation: getUsageExplanation(card1.plan, use),
        note: getPostLimitNote(card1.plan)
      });
    }

    const card2Pool = eligible
      .filter((c) => c.enough15 && !pickedIds.has(c.plan.id))
      .sort(byPriceAsc);
    const card2 = card2Pool[0] || null;
    if (card2) {
      pickedIds.add(card2.plan.id);
      cards.push({
        tier: 'Phổ biến',
        tierKey: 'pho-bien',
        plan: card2.plan,
        price: card2.price,
        effectiveDays: card2.effectiveDays,
        requestedDays: d,
        pricePerDay: card2.pricePerDay,
        explanation: getUsageExplanation(card2.plan, use),
        note: getPostLimitNote(card2.plan)
      });
    }

    const unlPool = eligible
      .filter((c) => c.plan.family === 'Unlimited' && !pickedIds.has(c.plan.id))
      .sort(byPriceAsc);
    let card3 = unlPool[0] || null;
    if (!card3) {
      const refPrice = card2 ? card2.price : card1 ? card1.price : Infinity;
      const altPool = eligible
        .filter((c) => !pickedIds.has(c.plan.id) && c.price <= 2 * refPrice)
        .sort((a, b) => b.dailyCap - a.dailyCap || a.price - b.price);
      card3 = altPool[0] || null;
    }
    if (card3) {
      pickedIds.add(card3.plan.id);
      cards.push({
        tier: 'Thoải mái',
        tierKey: 'thoai-mai',
        plan: card3.plan,
        price: card3.price,
        effectiveDays: card3.effectiveDays,
        requestedDays: d,
        pricePerDay: card3.pricePerDay,
        explanation: getUsageExplanation(card3.plan, use),
        note: getPostLimitNote(card3.plan)
      });
    }

    return { cards, overMaxDays: false, noExactEnough: false, message: '' };
  }

  /* ---------- Module: ui (toast, clipboard, nav) ---------- */
  let toastTimer = null;
  function showToast(msg) {
    const el = document.getElementById('ll-toast');
    if (!el) return;
    el.textContent = msg;
    el.hidden = false;
    if (toastTimer) clearTimeout(toastTimer);
    toastTimer = setTimeout(() => {
      el.hidden = true;
    }, 3600);
  }

  async function copyText(text) {
    if (navigator.clipboard && navigator.clipboard.writeText) {
      try {
        await navigator.clipboard.writeText(text);
        return true;
      } catch (_) {
        // fallback below
      }
    }
    try {
      const ta = document.createElement('textarea');
      ta.value = text;
      ta.setAttribute('readonly', '');
      ta.style.position = 'fixed';
      ta.style.left = '-9999px';
      document.body.appendChild(ta);
      ta.select();
      const ok = document.execCommand('copy');
      document.body.removeChild(ta);
      return ok;
    } catch (_) {
      return false;
    }
  }

  function generateOrderCode() {
    const today = getTodayVN();
    let suffix = '';
    for (let i = 0; i < 4; i++) {
      let idx = 0;
      if (global.crypto && global.crypto.getRandomValues) {
        const arr = new Uint32Array(1);
        global.crypto.getRandomValues(arr);
        idx = arr[0] % ORDER_ALPHABET.length;
      } else {
        idx = Math.floor(Math.random() * ORDER_ALPHABET.length);
      }
      suffix += ORDER_ALPHABET.charAt(idx);
    }
    return `LL-${today.mmdd}-${suffix}`;
  }

  function buildOrderMessage(ctx) {
    const qty = Math.max(1, Math.floor(Number(ctx.qty) || 1));
    const unitPrice = Number(ctx.price) || 0;
    const totalPrice = unitPrice * qty;
    const isPhysical = Boolean(ctx.physicalSim);
    const simTypeText = isPhysical ? 'SIM vật lý' : 'eSIM';

    const lines = [
      `Chào eSIM Lingling 👋 Mình muốn đặt ${simTypeText}:`,
      `• Mã đơn: ${ctx.orderCode}`,
      `• Điểm đến: ${ctx.destination}${ctx.region && ctx.region !== ctx.destination ? ' (' + ctx.region + ')' : ''}`,
      `• Loại SIM: ${simTypeText}`,
      `• Gói: ${ctx.planLabel} – ${ctx.days} ngày`,
      `• Số lượng: ${qty} SIM`,
      `• Tổng giá: ${formatVND(totalPrice)}${qty > 1 ? ' (' + formatVND(unitPrice) + '/SIM)' : ''}`,
      `• Ngày bắt đầu dùng: ${formatDateVN(ctx.startDate)}`
    ];
    if (ctx.name && ctx.name.trim()) {
      lines.push(`• Họ tên: ${ctx.name.trim()}`);
    }
    if (ctx.email && ctx.email.trim()) {
      lines.push(`• Email nhận QR: ${ctx.email.trim()}`);
    }
    if (isPhysical) {
      lines.push(`• SĐT nhận SIM: ${(ctx.phone || '').trim() || '...'}`);
      lines.push(`• Địa chỉ nhận SIM: ${(ctx.address || '').trim() || '...'}`);
    }
    if (ctx.refCode) {
      lines.push(`• Mã giới thiệu: ${ctx.refCode}`);
    }
    if (!isPhysical) {
      lines.push('✅ Mình đã kiểm tra điện thoại hỗ trợ eSIM.');
    }
    return lines.join('\n');
  }

  /* ---------- Shared Recommendation Cards Renderer ---------- */
  function renderRecCards(container, destData, region, days, useLevel, options) {
    if (!container) return;
    const opts = options || {};
    const result = recommendPlans(region, days, useLevel);

    while (container.firstChild) container.removeChild(container.firstChild);

    if (result.overMaxDays) {
      const box = document.createElement('div');
      box.className = 'callout callout--warn';
      box.style.gridColumn = '1 / -1';
      const p = document.createElement('p');
      p.style.margin = '0 0 12px';
      p.textContent = result.message;
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'btn btn-blue btn-sm';
      btn.textContent = 'Nhắn Zalo báo giá chuyến đi dài';
      btn.addEventListener('click', () => {
        handleConsultZalo(`Chào eSIM Lingling, mình cần eSIM ${region.name} cho chuyến đi ${days} ngày.`);
      });
      box.appendChild(p);
      box.appendChild(btn);
      container.appendChild(box);
      return;
    }

    if (result.message) {
      const notice = document.createElement('div');
      notice.className = 'callout callout--warn';
      notice.style.gridColumn = '1 / -1';
      notice.textContent = result.message;
      container.appendChild(notice);
    }

    result.cards.forEach((card) => {
      const isPopular = card.tierKey === 'pho-bien';
      const isOnlyCard = result.cards.length === 1;
      const hasTikTok =
        region.id === 'trung-quoc-dai-luc-tiktok' ||
        (card.plan.note && card.plan.note.toLowerCase().includes('tiktok'));

      const article = document.createElement('article');
      article.className = 'rec-card' + (isPopular ? ' rec-card--popular' : '');

      const cardHead = document.createElement('div');
      cardHead.className = 'rec-card-head';

      const top = document.createElement('div');
      top.className = 'rec-card-meta';
      const badgeRow = document.createElement('div');
      badgeRow.className = 'rec-badge-row';

      const badge = document.createElement('span');
      badge.className = 'rec-badge';
      badge.textContent = card.tier;
      badgeRow.appendChild(badge);

      if (hasTikTok) {
        const tkBadge = document.createElement('span');
        tkBadge.className = 'rec-badge rec-badge--tiktok';
        tkBadge.textContent = '✓ Dùng được TikTok';
        badgeRow.appendChild(tkBadge);
      }

      const title = document.createElement('h3');
      title.className = 'rec-title';
      title.textContent = card.plan.label;

      const fam = document.createElement('p');
      fam.className = 'rec-family';
      fam.textContent =
        card.effectiveDays > card.requestedDays
          ? `${card.plan.family} · Áp dụng mốc ${card.effectiveDays} ngày`
          : `${card.plan.family} · ${card.effectiveDays} ngày`;

      top.appendChild(badgeRow);
      top.appendChild(title);
      top.appendChild(fam);

      const priceBox = document.createElement('div');
      priceBox.className = 'rec-price-box';
      const priceEl = document.createElement('div');
      priceEl.className = 'rec-price';
      priceEl.textContent = formatVND(card.price);
      const perDayEl = document.createElement('div');
      perDayEl.className = 'rec-per-day';
      perDayEl.textContent = `Khoảng ${formatVND(card.pricePerDay)}/ngày`;
      priceBox.appendChild(priceEl);
      priceBox.appendChild(perDayEl);

      cardHead.appendChild(top);
      cardHead.appendChild(priceBox);

      const exp = document.createElement('p');
      exp.className = 'rec-explain';
      exp.textContent = card.explanation;

      const note = document.createElement('p');
      note.className = 'rec-note';
      note.textContent = card.note;

      const footer = document.createElement('div');
      footer.className = 'rec-footer';

      // Physical SIM checkbox option on each card with transparent delivery hint
      const physLabel = document.createElement('label');
      physLabel.className = 'physical-sim-opt';
      const physCheck = document.createElement('input');
      physCheck.type = 'checkbox';
      physCheck.setAttribute('data-card-physical', '1');
      const physSpan = document.createElement('span');
      physSpan.textContent = 'SIM vật lý';
      const physSub = document.createElement('span');
      physSub.className = 'physical-sim-sub';
      physSub.textContent = '(giao tận nơi)';
      physSpan.appendChild(physSub);
      physLabel.appendChild(physCheck);
      physLabel.appendChild(physSpan);

      const orderBtn = document.createElement('button');
      orderBtn.type = 'button';
      orderBtn.className =
        (isPopular || isOnlyCard ? 'btn btn-primary' : 'btn btn-cta-secondary') + ' btn-block';
      orderBtn.textContent = 'Đặt qua Zalo';
      orderBtn.addEventListener('click', () => {
        if (global.ESIMLinglingOpenOrder) {
          global.ESIMLinglingOpenOrder({
            destination: destData.name,
            region: region.name,
            planLabel: card.plan.label,
            days: card.effectiveDays,
            price: card.price,
            physicalSim: physCheck.checked
          });
        }
      });

      const detailLink = document.createElement('a');
      detailLink.className = 'rec-detail-link';
      if (opts.mode === 'home') {
        const suffix = isFileProtocol() ? 'index.html' : '';
        detailLink.href = `./esim-${destData.slug}/${suffix}?days=${encodeURIComponent(days)}&region=${encodeURIComponent(region.id)}#bang-gia`;
        detailLink.textContent = `Xem bảng giá chi tiết ${destData.name}`;
      } else {
        detailLink.href = `#plan-${card.plan.id}`;
        detailLink.textContent = 'Xem chi tiết gói trong bảng giá';
      }

      footer.appendChild(physLabel);
      footer.appendChild(orderBtn);
      footer.appendChild(detailLink);

      article.appendChild(cardHead);
      article.appendChild(exp);
      article.appendChild(note);
      article.appendChild(footer);
      container.appendChild(article);
    });
  }

  /* ---------- Module: order (Modal + Zalo flow) ---------- */
  const orderState = {
    orderCode: '',
    destination: '',
    region: '',
    planLabel: '',
    days: 5,
    price: 0,
    qty: 1,
    physicalSim: false
  };

  function initOrderModal() {
    const backdrop = document.getElementById('order-modal');
    if (!backdrop) return;

    const closeBtn = document.getElementById('order-close');
    const form = document.getElementById('order-form');
    const qtyInput = document.getElementById('order-qty');
    const qtyMinus = document.getElementById('order-qty-minus');
    const qtyPlus = document.getElementById('order-qty-plus');
    const physicalCheck = document.getElementById('order-physical-check');
    const physicalFields = document.getElementById('physical-sim-fields');
    const phoneInput = document.getElementById('order-phone');
    const addressInput = document.getElementById('order-address');
    const esimGroup = document.getElementById('order-esim-group');
    const esimCheck = document.getElementById('order-esim-check');
    const nameInput = document.getElementById('order-name');
    const emailInput = document.getElementById('order-email');
    const dateInput = document.getElementById('order-date');
    const errEl = document.getElementById('order-error');
    const previewEl = document.getElementById('order-preview');
    const copyBtn = document.getElementById('order-copy-btn');
    const whatsappBtn = document.getElementById('order-whatsapp-btn');

    const today = getTodayVN();
    const maxDate = getDateOffsetVN(MAX_START_DATE_DAYS);
    if (dateInput) {
      dateInput.min = today.iso;
      dateInput.max = maxDate.iso;
      if (!dateInput.value) dateInput.value = today.iso;
    }

    function syncPhysicalUI() {
      const isPhys = Boolean(physicalCheck && physicalCheck.checked);
      orderState.physicalSim = isPhys;
      if (physicalFields) physicalFields.hidden = !isPhys;
      if (phoneInput) phoneInput.required = isPhys;
      if (addressInput) addressInput.required = isPhys;
      if (esimGroup) esimGroup.hidden = isPhys;
      if (esimCheck) esimCheck.required = !isPhys;
      const typeEl = document.getElementById('sum-type');
      if (typeEl) typeEl.textContent = isPhys ? 'SIM vật lý' : 'eSIM';
      const delivStep = document.getElementById('order-step-delivery');
      if (delivStep) {
        delivStep.textContent = isPhys
          ? 'Shop xác nhận địa chỉ, phí giao hàng và gửi SIM vật lý tận nơi qua Zalo 0866.913.918.'
          : 'Nhận mã QR eSIM qua email trong 5–15 phút (8:00 – 22:00 hằng ngày), hỗ trợ chậm hơn ngoài khung giờ.';
      }
    }

    function syncPriceSummary() {
      const qty = Math.max(1, Math.min(20, parseInt((qtyInput && qtyInput.value) || '1', 10) || 1));
      orderState.qty = qty;
      if (qtyInput) qtyInput.value = String(qty);
      const total = orderState.price * qty;
      const priceEl = document.getElementById('sum-price');
      if (priceEl) {
        priceEl.textContent = qty > 1 ? `${formatVND(total)} (${qty} × ${formatVND(orderState.price)})` : formatVND(total);
      }
    }

    function updatePreview() {
      syncPriceSummary();
      syncPhysicalUI();
      if (!previewEl) return;
      const msg = buildOrderMessage({
        orderCode: orderState.orderCode,
        destination: orderState.destination,
        region: orderState.region,
        planLabel: orderState.planLabel,
        days: orderState.days,
        price: orderState.price,
        qty: orderState.qty,
        physicalSim: orderState.physicalSim,
        name: (nameInput && nameInput.value) || '',
        email: (emailInput && emailInput.value) || '',
        startDate: (dateInput && dateInput.value) || today.iso,
        phone: (phoneInput && phoneInput.value) || '',
        address: (addressInput && addressInput.value) || '',
        refCode: referral.getCode()
      });
      previewEl.value = msg;
    }

    function openModal(payload) {
      orderState.orderCode = generateOrderCode();
      orderState.destination = payload.destination || '';
      orderState.region = payload.region || '';
      orderState.planLabel = payload.planLabel || '';
      orderState.days = Number(payload.days) || 5;
      orderState.price = Number(payload.price) || 0;
      orderState.qty = 1;
      orderState.physicalSim = Boolean(payload.physicalSim);

      const setTxt = (id, val) => {
        const el = document.getElementById(id);
        if (el) el.textContent = val;
      };
      setTxt('sum-dest', orderState.destination);
      setTxt('sum-region', orderState.region);
      setTxt('sum-plan', `${orderState.planLabel} – ${orderState.days} ngày`);
      setTxt('sum-code', orderState.orderCode);

      if (qtyInput) qtyInput.value = '1';
      if (physicalCheck) physicalCheck.checked = orderState.physicalSim;
      if (errEl) errEl.textContent = '';
      if (dateInput) {
        const curToday = getTodayVN();
        const curMax = getDateOffsetVN(MAX_START_DATE_DAYS);
        dateInput.min = curToday.iso;
        dateInput.max = curMax.iso;
        if (!dateInput.value || dateInput.value < curToday.iso || dateInput.value > curMax.iso) {
          dateInput.value = curToday.iso;
        }
      }
      updatePreview();

      backdrop.hidden = false;
      document.body.classList.add('modal-open');
      if (orderState.physicalSim && phoneInput) phoneInput.focus();
      else if (dateInput) dateInput.focus();
    }

    function closeModal() {
      backdrop.hidden = true;
      document.body.classList.remove('modal-open');
    }

    if (closeBtn) closeBtn.addEventListener('click', closeModal);
    backdrop.addEventListener('click', (e) => {
      if (e.target === backdrop) closeModal();
    });
    document.addEventListener('keydown', (e) => {
      if (e.key === 'Escape' && !backdrop.hidden) closeModal();
    });

    if (qtyMinus) {
      qtyMinus.addEventListener('click', () => {
        if (qtyInput) qtyInput.value = String(Math.max(1, (parseInt(qtyInput.value, 10) || 1) - 1));
        updatePreview();
      });
    }
    if (qtyPlus) {
      qtyPlus.addEventListener('click', () => {
        if (qtyInput) qtyInput.value = String(Math.min(20, (parseInt(qtyInput.value, 10) || 1) + 1));
        updatePreview();
      });
    }

    [qtyInput, nameInput, emailInput, dateInput, phoneInput, addressInput].forEach((inp) => {
      if (inp) inp.addEventListener('input', updatePreview);
    });
    if (physicalCheck) physicalCheck.addEventListener('change', updatePreview);

    if (copyBtn) {
      copyBtn.addEventListener('click', async () => {
        updatePreview();
        const ok = await copyText(previewEl.value);
        showToast(ok ? 'Đã sao chép nội dung tin nhắn!' : 'Hãy chọn toàn bộ khung tin nhắn để sao chép.');
      });
    }

    function validateAndBuildOrder() {
      if (errEl) errEl.textContent = '';

      const qty = Math.max(1, Math.min(20, parseInt((qtyInput && qtyInput.value) || '1', 10) || 1));
      const isPhys = Boolean(physicalCheck && physicalCheck.checked);
      const name = (nameInput ? nameInput.value : '').trim();
      const email = (emailInput ? emailInput.value : '').trim();
      const startDate = (dateInput ? dateInput.value : '').trim();
      const phone = (phoneInput ? phoneInput.value : '').trim();
      const address = (addressInput ? addressInput.value : '').trim();
      const todayIso = getTodayVN().iso;
      const maxIso = getDateOffsetVN(MAX_START_DATE_DAYS).iso;

      if (name.length > 60) {
        errEl.textContent = 'Họ tên tối đa 60 ký tự.';
        nameInput.focus();
        return null;
      }
      if (email && (email.length > 100 || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email))) {
        errEl.textContent = 'Địa chỉ email chưa đúng định dạng (bạn có thể để trống nếu không cần nhận qua email).';
        emailInput.focus();
        return null;
      }
      if (!startDate || startDate < todayIso || startDate > maxIso) {
        errEl.textContent = 'Ngày bắt đầu dùng chỉ hợp lệ trong vòng 90 ngày kể từ hôm nay.';
        dateInput.focus();
        return null;
      }
      if (isPhys) {
        if (!phone || !/^[0-9+\s.-]{8,20}$/.test(phone)) {
          errEl.textContent = 'Vui lòng nhập số điện thoại hợp lệ để nhận SIM vật lý.';
          phoneInput.focus();
          return null;
        }
        if (!address || address.length < 5 || address.length > 200) {
          errEl.textContent = 'Vui lòng nhập địa chỉ nhận SIM vật lý đầy đủ (tối đa 200 ký tự).';
          addressInput.focus();
          return null;
        }
      } else if (esimCheck && !esimCheck.checked) {
        errEl.textContent = 'Vui lòng xác nhận điện thoại của bạn có hỗ trợ eSIM (hoặc tích chọn Nhận SIM vật lý).';
        esimCheck.focus();
        return null;
      }

      const msg = buildOrderMessage({
        orderCode: orderState.orderCode,
        destination: orderState.destination,
        region: orderState.region,
        planLabel: orderState.planLabel,
        days: orderState.days,
        price: orderState.price,
        qty,
        physicalSim: isPhys,
        name,
        email,
        startDate,
        phone,
        address,
        refCode: referral.getCode()
      });
      if (previewEl) previewEl.value = msg;
      return msg;
    }

    if (form) {
      form.addEventListener('submit', async (e) => {
        e.preventDefault();
        const msg = validateAndBuildOrder();
        if (!msg) return;
        const copied = await copyText(msg);
        showToast(
          copied
            ? 'Đã sao chép! Dán vào Zalo rồi bấm Gửi'
            : 'Mở Zalo và sao chép tin nhắn ở khung bên trên rồi bấm Gửi'
        );
        global.open(ZALO_URL, '_blank', 'noopener,noreferrer');
      });
    }

    if (whatsappBtn) {
      whatsappBtn.addEventListener('click', async () => {
        const msg = validateAndBuildOrder();
        if (!msg) return;
        await copyText(msg);
        showToast('Đang mở WhatsApp kèm nội dung đơn hàng...');
        global.open(`${WHATSAPP_URL}?text=${encodeURIComponent(msg)}`, '_blank', 'noopener,noreferrer');
      });
    }

    global.ESIMLinglingOpenOrder = openModal;
  }

  /* ---------- Module: Homepage Instant Finder ---------- */
  function initHomeFinder() {
    const allDataScript = document.getElementById('all-dest-data');
    const finderEl = document.getElementById('home-finder');
    if (!allDataScript || !finderEl) return;

    let allDests = [];
    try {
      allDests = JSON.parse(allDataScript.textContent) || [];
    } catch (_) {
      return;
    }
    if (allDests.length === 0) return;

    const searchInput = document.getElementById('finder-dest-input');
    const listEl = document.getElementById('finder-dest-list');
    const daysInput = document.getElementById('finder-days');
    const daysMinus = document.getElementById('days-minus');
    const daysPlus = document.getElementById('days-plus');
    const over30El = document.getElementById('days-over30');
    const destChips = finderEl.querySelectorAll('[data-dest-chip]');
    const dayChips = finderEl.querySelectorAll('[data-day-chip]');
    const regionTabsEl = document.getElementById('home-region-tabs');
    const regionNoteEl = document.getElementById('home-region-note');
    const recSummaryEl = document.getElementById('home-rec-summary');
    const recContainer = document.getElementById('home-rec-cards');
    const fullTableLink = document.getElementById('home-full-table-link');
    const fullTableCta = document.getElementById('home-full-table-cta');

    let selectedSlug = allDests[0].slug;
    let selectedRegionId = allDests[0].regions[0].id;
    let selectedDays = 5;

    function getDest() {
      return allDests.find((d) => d.slug === selectedSlug) || allDests[0];
    }

    function getRegion(dest) {
      return dest.regions.find((r) => r.id === selectedRegionId) || dest.regions[0];
    }

    function renderRegionTabs(dest) {
      if (!regionTabsEl) return;
      while (regionTabsEl.firstChild) regionTabsEl.removeChild(regionTabsEl.firstChild);
      if (dest.regions.length <= 1) {
        regionTabsEl.hidden = true;
      } else {
        regionTabsEl.hidden = false;
        dest.regions.forEach((r) => {
          const btn = document.createElement('button');
          btn.type = 'button';
          const active = r.id === selectedRegionId;
          btn.className = 'tab-btn' + (active ? ' is-active' : '');
          btn.setAttribute('role', 'tab');
          btn.setAttribute('aria-selected', active ? 'true' : 'false');
          btn.textContent = r.name;
          btn.addEventListener('click', () => {
            selectedRegionId = r.id;
            renderInstantResults();
          });
          regionTabsEl.appendChild(btn);
        });
      }

      if (regionNoteEl) {
        if (dest.slug === 'singapore' || dest.slug === 'malaysia') {
          regionNoteEl.hidden = false;
          regionNoteEl.textContent = `Mẹo tiết kiệm: Các vùng đa quốc gia (Singapore + Malaysia...) được đưa lên đầu vì dùng tốt ngay tại ${dest.name} với nhiều mốc ngày và giá tiết kiệm hơn gói đơn lẻ.`;
        } else if (dest.slug === 'trung-quoc') {
          regionNoteEl.hidden = false;
          regionNoteEl.textContent = 'Dùng trực tiếp Google, Facebook, Zalo không cần VPN. Riêng TikTok chọn tab Trung Quốc đại lục TikTok; đi kèm Hồng Kông/Macao chọn tab Trung Quốc + Hồng Kông + Macao.';
        } else {
          regionNoteEl.hidden = true;
        }
      }
    }

    function renderInstantResults() {
      const dest = getDest();
      if (!dest.regions.some((r) => r.id === selectedRegionId)) {
        selectedRegionId = dest.regions[0].id;
      }
      const region = getRegion(dest);

      renderRegionTabs(dest);

      if (recSummaryEl) {
        recSummaryEl.textContent = `Gợi ý cho ${region.name} · ${selectedDays} ngày`;
      }
      const suffix = isFileProtocol() ? 'index.html' : '';
      const tableUrl = `./esim-${dest.slug}/${suffix}?days=${encodeURIComponent(selectedDays)}&region=${encodeURIComponent(region.id)}#bang-gia`;
      if (fullTableLink) {
        fullTableLink.href = tableUrl;
        fullTableLink.textContent = `xem bảng giá chi tiết ${dest.name}`;
      }
      if (fullTableCta) {
        fullTableCta.href = tableUrl;
        fullTableCta.textContent = `Xem bảng giá chi tiết ${dest.name} (1–30 ngày) →`;
      }

      renderRecCards(recContainer, dest, region, selectedDays, 'vua', { mode: 'home' });
    }

    function setDestination(slug) {
      const found = allDests.find((d) => d.slug === slug);
      if (!found) return;
      selectedSlug = found.slug;
      selectedRegionId = found.regions[0].id;
      if (searchInput) searchInput.value = found.name;
      destChips.forEach((chip) => {
        const active = chip.getAttribute('data-dest-chip') === found.slug;
        chip.classList.toggle('is-active', active);
        chip.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      if (listEl) listEl.hidden = true;
      renderInstantResults();
    }

    function setDays(val) {
      const n = parseInt(val, 10);
      if (Number.isNaN(n)) return;
      selectedDays = Math.max(1, n);
      if (daysInput) daysInput.value = String(selectedDays);
      if (over30El) over30El.hidden = selectedDays <= 30;
      dayChips.forEach((c) => {
        const active = Number(c.getAttribute('data-day-chip')) === selectedDays;
        c.classList.toggle('is-active', active);
        c.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      renderInstantResults();
    }

    function filterDestinations(query) {
      const q = stripAccents(query);
      if (!q) return allDests;
      return allDests.filter((d) => {
        if (stripAccents(d.name).includes(q) || d.slug.includes(q)) return true;
        const kws = DEST_KEYWORDS[d.slug] || [];
        return kws.some((k) => k.includes(q) || q.includes(k));
      });
    }

    function renderAutocomplete(items) {
      if (!listEl) return;
      while (listEl.firstChild) listEl.removeChild(listEl.firstChild);
      if (items.length === 0) {
        const li = document.createElement('li');
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'autocomplete-item';
        btn.textContent = 'Chưa thấy điểm đến? Nhắn Zalo 0866.913.918 để được báo giá 100+ nước';
        btn.addEventListener('click', () => {
          listEl.hidden = true;
          handleConsultZalo('Chào eSIM Lingling, mình muốn hỏi gói eSIM cho điểm đến khác.');
        });
        li.appendChild(btn);
        listEl.appendChild(li);
        listEl.hidden = false;
        return;
      }
      items.forEach((d) => {
        const li = document.createElement('li');
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'autocomplete-item';
        const left = document.createElement('span');
        left.className = 'autocomplete-left';
        const img = document.createElement('img');
        img.src = `./assets/img/flags/${d.slug}.svg`;
        img.alt = d.name;
        img.width = 24;
        img.height = 18;
        img.className = 'flag-icon';
        const nameSpan = document.createElement('span');
        nameSpan.textContent = d.name;
        left.appendChild(img);
        left.appendChild(nameSpan);

        const priceSpan = document.createElement('span');
        priceSpan.className = 'autocomplete-price';
        priceSpan.textContent = `từ ${formatVND(d.min_price)}`;

        btn.appendChild(left);
        btn.appendChild(priceSpan);
        btn.addEventListener('click', () => setDestination(d.slug));
        li.appendChild(btn);
        listEl.appendChild(li);
      });
      listEl.hidden = false;
    }

    if (searchInput) {
      searchInput.addEventListener('focus', () => renderAutocomplete(filterDestinations(searchInput.value)));
      searchInput.addEventListener('input', () => {
        const matches = filterDestinations(searchInput.value);
        renderAutocomplete(matches);
        if (matches.length === 1) {
          selectedSlug = matches[0].slug;
          selectedRegionId = matches[0].regions[0].id;
          renderInstantResults();
        }
      });
      document.addEventListener('click', (e) => {
        if (listEl && !finderEl.contains(e.target)) listEl.hidden = true;
      });
    }

    destChips.forEach((chip) => {
      chip.addEventListener('click', () => setDestination(chip.getAttribute('data-dest-chip')));
    });

    dayChips.forEach((chip) => {
      chip.addEventListener('click', () => setDays(chip.getAttribute('data-day-chip')));
    });

    if (daysMinus) daysMinus.addEventListener('click', () => setDays(Math.max(1, selectedDays - 1)));
    if (daysPlus) daysPlus.addEventListener('click', () => setDays(Math.min(60, selectedDays + 1)));
    if (daysInput) daysInput.addEventListener('input', () => setDays(daysInput.value));

    renderInstantResults();
  }

  /* ---------- Module: Destination Page Interactive Recommender & Table ---------- */
  function initDestinationPage() {
    const dataScript = document.getElementById('dest-data');
    if (!dataScript) return;

    let destData = null;
    try {
      destData = JSON.parse(dataScript.textContent);
    } catch (_) {
      return;
    }

    const params = new URLSearchParams(global.location.search);
    let currentDays = parseInt(params.get('days') || '5', 10);
    if (!Number.isFinite(currentDays) || currentDays < 1) currentDays = 5;
    let currentUse = params.get('use');
    if (currentUse !== 'it' && currentUse !== 'nhieu') currentUse = 'vua';

    const requestedRegion = params.get('region');
    let currentRegionId =
      destData.regions.some((r) => r.id === requestedRegion)
        ? requestedRegion
        : destData.regions[0].id;

    const daysInput = document.getElementById('dest-days');
    const daysMinus = document.getElementById('dest-days-minus');
    const daysPlus = document.getElementById('dest-days-plus');
    const over30El = document.getElementById('dest-days-over30');
    const dayChips = document.querySelectorAll('[data-dest-day-chip]');
    const regionTabs = document.querySelectorAll('[data-region-tab]');
    const recContainer = document.getElementById('rec-cards-container');
    const recSummaryEl = document.getElementById('rec-summary');
    const tablePanels = document.querySelectorAll('[data-region-panel]');

    function getRegion() {
      return destData.regions.find((r) => r.id === currentRegionId) || destData.regions[0];
    }

    function syncUrl() {
      try {
        const url = new URL(global.location.href);
        url.searchParams.set('days', String(currentDays));
        if (destData.regions.length > 1) {
          url.searchParams.set('region', currentRegionId);
        }
        global.history.replaceState({}, '', url.toString());
      } catch (_) {
        // Ignore on file:// origins
      }
    }

    function updateControlsUI() {
      if (daysInput) daysInput.value = String(currentDays);
      if (over30El) over30El.hidden = currentDays <= 30;
      dayChips.forEach((c) => {
        const active = Number(c.getAttribute('data-dest-day-chip')) === currentDays;
        c.classList.toggle('is-active', active);
        c.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      regionTabs.forEach((tab) => {
        const active = tab.getAttribute('data-region-tab') === currentRegionId;
        tab.classList.toggle('is-active', active);
        tab.setAttribute('aria-selected', active ? 'true' : 'false');
      });
      tablePanels.forEach((panel) => {
        panel.hidden = panel.getAttribute('data-region-panel') !== currentRegionId;
      });
    }

    function refresh() {
      updateControlsUI();
      const region = getRegion();
      if (recSummaryEl) {
        recSummaryEl.textContent = `Gợi ý cho ${region.name} · ${currentDays} ngày`;
      }
      renderRecCards(recContainer, destData, region, currentDays, currentUse, { mode: 'dest' });
      syncUrl();
    }

    if (daysMinus) {
      daysMinus.addEventListener('click', () => {
        currentDays = Math.max(1, currentDays - 1);
        refresh();
      });
    }
    if (daysPlus) {
      daysPlus.addEventListener('click', () => {
        currentDays = Math.min(60, currentDays + 1);
        refresh();
      });
    }
    if (daysInput) {
      daysInput.addEventListener('input', () => {
        const n = parseInt(daysInput.value, 10);
        if (!Number.isNaN(n) && n >= 1) {
          currentDays = n;
          refresh();
        }
      });
    }

    dayChips.forEach((c) => {
      c.addEventListener('click', () => {
        currentDays = parseInt(c.getAttribute('data-dest-day-chip'), 10);
        refresh();
      });
    });

    regionTabs.forEach((tab) => {
      tab.addEventListener('click', () => {
        currentRegionId = tab.getAttribute('data-region-tab');
        refresh();
      });
    });

    // Wire up static & dynamic price table cell buttons via event delegation
    document.addEventListener('click', (e) => {
      const btn = e.target.closest('[data-pick-plan]');
      if (!btn) return;
      const cardEl = btn.closest('.rec-card');
      const cardPhys = cardEl ? cardEl.querySelector('[data-card-physical]') : null;
      if (global.ESIMLinglingOpenOrder) {
        global.ESIMLinglingOpenOrder({
          destination: btn.getAttribute('data-dest-name') || destData.name,
          region: btn.getAttribute('data-region-name') || getRegion().name,
          planLabel: btn.getAttribute('data-plan-label') || '',
          days: parseInt(btn.getAttribute('data-days'), 10) || 5,
          price: parseInt(btn.getAttribute('data-price'), 10) || 0,
          physicalSim: Boolean(cardPhys && cardPhys.checked)
        });
      }
    });

    // Wire up "Số ngày khác (1-30)" selector in each region table
    document.querySelectorAll('[data-custom-day-select]').forEach((selectEl) => {
      const regionId = selectEl.getAttribute('data-custom-day-select');
      const region = destData.regions.find((r) => r.id === regionId);
      if (!region) return;

      const updateCustomColumn = () => {
        const chosenDay = parseInt(selectEl.value, 10);
        const panel = document.querySelector(`[data-region-panel="${regionId}"]`);
        if (!panel) return;
        panel.querySelectorAll('[data-custom-day-head]').forEach((th) => {
          th.textContent = `${chosenDay} ngày`;
        });
        panel.querySelectorAll('[data-custom-price-cell]').forEach((td) => {
          const planId = td.getAttribute('data-custom-price-cell');
          const plan = region.plans.find((p) => p.id === planId);
          while (td.firstChild) td.removeChild(td.firstChild);
          const pricing = plan ? getPlanPriceForDays(plan, chosenDay) : null;
          if (!pricing) {
            const dash = document.createElement('span');
            dash.className = 'price-empty';
            dash.textContent = '–';
            td.appendChild(dash);
          } else {
            const btn = document.createElement('button');
            btn.type = 'button';
            btn.className = 'price-pick-btn';
            btn.setAttribute('data-pick-plan', '1');
            btn.setAttribute('data-region-name', region.name);
            btn.setAttribute('data-plan-label', plan.label);
            btn.setAttribute('data-days', String(pricing.effectiveDays));
            btn.setAttribute('data-price', String(pricing.price));
            btn.textContent = formatVND(pricing.price);
            if (pricing.effectiveDays > chosenDay) {
              btn.title = `Áp dụng mốc ${pricing.effectiveDays} ngày`;
            }
            td.appendChild(btn);
          }
        });
      };

      selectEl.addEventListener('change', updateCustomColumn);
      updateCustomColumn();
    });

    refresh();
  }

  /* ---------- Module: General UI (Menu, Consult Zalo, Guide Tabs) ---------- */
  async function handleConsultZalo(customText) {
    const ref = referral.getCode();
    let msg = customText || 'Chào eSIM Lingling 👋 Mình cần tư vấn chọn gói eSIM du lịch phù hợp.';
    if (ref) msg += `\n• Mã giới thiệu: ${ref}`;
    const copied = await copyText(msg);
    showToast(copied ? 'Đã sao chép lời chào! Dán vào Zalo rồi bấm Gửi' : 'Đang mở Zalo eSIM Lingling...');
    global.open(ZALO_URL, '_blank', 'noopener,noreferrer');
  }

  async function handleConsultWhatsApp(customText) {
    const ref = referral.getCode();
    let msg = customText || 'Chào eSIM Lingling 👋 Mình cần tư vấn chọn gói eSIM du lịch phù hợp.';
    if (ref) msg += `\n• Mã giới thiệu: ${ref}`;
    await copyText(msg);
    showToast('Đang mở WhatsApp eSIM Lingling...');
    global.open(`${WHATSAPP_URL}?text=${encodeURIComponent(msg)}`, '_blank', 'noopener,noreferrer');
  }

  function initCommonUI() {
    if (isFileProtocol()) {
      document.querySelectorAll('a[href]').forEach((a) => {
        const href = a.getAttribute('href');
        if (!href || href.startsWith('http') || href.startsWith('#') || href.startsWith('mailto:') || href.startsWith('tel:')) return;
        const hashIdx = href.indexOf('#');
        const base = hashIdx >= 0 ? href.slice(0, hashIdx) : href;
        const hash = hashIdx >= 0 ? href.slice(hashIdx) : '';
        if (base.endsWith('/')) {
          a.setAttribute('href', base + 'index.html' + hash);
        }
      });
    }

    const menuBtn = document.getElementById('menu-toggle');
    const mobileNav = document.getElementById('nav-mobile');
    if (menuBtn && mobileNav) {
      menuBtn.addEventListener('click', () => {
        const open = mobileNav.classList.toggle('is-open');
        menuBtn.setAttribute('aria-expanded', open ? 'true' : 'false');
      });
    }

    document.querySelectorAll('[data-zalo-consult]').forEach((el) => {
      el.addEventListener('click', (e) => {
        e.preventDefault();
        const topic = el.getAttribute('data-zalo-topic');
        const text =
          topic === '24h'
            ? 'Chào eSIM Lingling 👋 Mình muốn hỏi gói data theo 24 giờ.'
            : topic === 'partner'
              ? 'Chào eSIM Lingling 👋 Mình muốn đăng ký mã giới thiệu cộng tác viên / đại lý.'
              : el.getAttribute('data-zalo-msg') || '';
        handleConsultZalo(text);
      });
    });

    document.querySelectorAll('[data-wa-consult]').forEach((el) => {
      el.addEventListener('click', (e) => {
        e.preventDefault();
        handleConsultWhatsApp(el.getAttribute('data-wa-msg') || '');
      });
    });

    const osTabs = document.querySelectorAll('[data-os-tab]');
    if (osTabs.length > 0) {
      osTabs.forEach((tab) => {
        tab.addEventListener('click', () => {
          const target = tab.getAttribute('data-os-tab');
          osTabs.forEach((t) => {
            const active = t.getAttribute('data-os-tab') === target;
            t.classList.toggle('is-active', active);
            t.setAttribute('aria-selected', active ? 'true' : 'false');
          });
          document.querySelectorAll('[data-os-panel]').forEach((p) => {
            p.hidden = p.getAttribute('data-os-panel') !== target;
          });
        });
      });
    }
  }

  /* ---------- Bootstrap ---------- */
  function init() {
    referral.captureFromUrl();
    initCommonUI();
    initOrderModal();
    initHomeFinder();
    initDestinationPage();
  }

  if (typeof document !== 'undefined') {
    if (document.readyState === 'loading') {
      document.addEventListener('DOMContentLoaded', init);
    } else {
      init();
    }
  }

  global.ESIMLingling = {
    stripAccents,
    formatVND,
    parseDataGB,
    getNeedPerDay,
    getPlanPriceForDays,
    recommendPlans,
    buildOrderMessage,
    generateOrderCode
  };
})(typeof window !== 'undefined' ? window : globalThis);
