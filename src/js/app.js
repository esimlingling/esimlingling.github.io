/* eSIM Lingling — Vanilla ES2020 Frontend
   Modules: referral, recommender (pure), finder, order, ui
   Zero external dependencies. Never uses innerHTML with user input.
*/
(function (global) {
  'use strict';

  const ZALO_PHONE = '0866913918';
  const ZALO_URL = 'https://zalo.me/' + ZALO_PHONE;
  const REF_KEY = 'll_ref';
  const REF_TTL_MS = 30 * 24 * 60 * 60 * 1000;
  const ORDER_ALPHABET = '23456789ABCDEFGHJKMNPQRSTUVWXYZ';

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

  function getTodayVN() {
    const now = new Date();
    const vnMs = now.getTime() + 7 * 60 * 60 * 1000;
    const d = new Date(vnMs);
    const yyyy = d.getUTCFullYear();
    const mm = String(d.getUTCMonth() + 1).padStart(2, '0');
    const dd = String(d.getUTCDate()).padStart(2, '0');
    return { yyyy, mm, dd, iso: `${yyyy}-${mm}-${dd}`, mmdd: `${mm}${dd}` };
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
        // Ignore storage errors (private browsing, disabled storage)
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
    // Match GB or MB, explicitly excluding Mbps / MBps
    const match = /(\d+(?:[.,]\d+)?)\s*(GB|MB)(?!ps)\b/i.exec(text);
    if (!match) return null;
    const num = parseFloat(match[1].replace(',', '.'));
    if (!Number.isFinite(num) || num <= 0) return null;
    return match[2].toUpperCase() === 'MB' ? num / 1000 : num;
  }

  function getNeedPerDay(useLevel) {
    if (useLevel === 'it') return 0.5;
    if (useLevel === 'nhieu') return 2;
    return 1; // 'vua' default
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
    if (plan.note && plan.note.trim()) return plan.note.trim();
    if (plan.family === 'Theo ngày') {
      return 'Hết data trong ngày thì mất kết nối đến khi sang ngày mới (tính theo ngày lịch).';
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
      // Fallback: largest capacity plan + Zalo consult note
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
        message: 'Chưa có gói đủ mức dùng bạn chọn. Xem gói dung lượng lớn nhất bên dưới hoặc nhắn Zalo để được tư vấn.'
      };
    }

    const pickedIds = new Set();
    const cards = [];

    // Card 1: Tiết kiệm — cheapest enough plan, excluding Unlimited unless no other exists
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

    // Card 2: Phổ biến — cheapest enough plan with capacity >= 1.5 * need, distinct from card 1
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

    // Card 3: Thoải mái — cheapest Unlimited; else largest capacity <= 2 * card2.price (or card1.price)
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
        // fall through to execCommand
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
    const lines = [
      'Chào eSIM Lingling 👋 Mình muốn đặt eSIM:',
      `• Mã đơn: ${ctx.orderCode}`,
      `• Điểm đến: ${ctx.destination}${ctx.region && ctx.region !== ctx.destination ? ' (' + ctx.region + ')' : ''}`,
      `• Gói: ${ctx.planLabel} – ${ctx.days} ngày`,
      `• Giá: ${formatVND(ctx.price)}`,
      `• Họ tên: ${ctx.name}`,
      `• Email nhận QR: ${ctx.email}`,
      `• Ngày bắt đầu dùng: ${formatDateVN(ctx.startDate)}`
    ];
    if (ctx.note && ctx.note.trim()) {
      lines.push(`• Ghi chú: ${ctx.note.trim()}`);
    }
    if (ctx.refCode) {
      lines.push(`• Mã giới thiệu: ${ctx.refCode}`);
    }
    lines.push('✅ Mình đã kiểm tra điện thoại hỗ trợ eSIM.');
    return lines.join('\n');
  }

  /* ---------- Module: order (Modal + Zalo flow) ---------- */
  const orderState = {
    orderCode: '',
    destination: '',
    region: '',
    planLabel: '',
    days: 5,
    price: 0
  };

  function initOrderModal() {
    const backdrop = document.getElementById('order-modal');
    if (!backdrop) return;

    const closeBtn = document.getElementById('order-close');
    const form = document.getElementById('order-form');
    const nameInput = document.getElementById('order-name');
    const emailInput = document.getElementById('order-email');
    const dateInput = document.getElementById('order-date');
    const noteInput = document.getElementById('order-note');
    const esimCheck = document.getElementById('order-esim-check');
    const errEl = document.getElementById('order-error');
    const previewEl = document.getElementById('order-preview');
    const copyBtn = document.getElementById('order-copy-btn');

    const today = getTodayVN();
    if (dateInput) {
      dateInput.min = today.iso;
      if (!dateInput.value) dateInput.value = today.iso;
    }

    function updatePreview() {
      if (!previewEl) return;
      const msg = buildOrderMessage({
        orderCode: orderState.orderCode,
        destination: orderState.destination,
        region: orderState.region,
        planLabel: orderState.planLabel,
        days: orderState.days,
        price: orderState.price,
        name: (nameInput && nameInput.value.trim()) || '...',
        email: (emailInput && emailInput.value.trim()) || '...',
        startDate: (dateInput && dateInput.value) || today.iso,
        note: (noteInput && noteInput.value) || '',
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

      const setTxt = (id, val) => {
        const el = document.getElementById(id);
        if (el) el.textContent = val;
      };
      setTxt('sum-dest', orderState.destination);
      setTxt('sum-region', orderState.region);
      setTxt('sum-plan', `${orderState.planLabel} – ${orderState.days} ngày`);
      setTxt('sum-price', formatVND(orderState.price));
      setTxt('sum-code', orderState.orderCode);

      if (errEl) errEl.textContent = '';
      if (dateInput && !dateInput.value) dateInput.value = getTodayVN().iso;
      updatePreview();

      backdrop.hidden = false;
      document.body.classList.add('modal-open');
      if (nameInput) nameInput.focus();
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

    [nameInput, emailInput, dateInput, noteInput].forEach((inp) => {
      if (inp) inp.addEventListener('input', updatePreview);
    });

    if (copyBtn) {
      copyBtn.addEventListener('click', async () => {
        updatePreview();
        const ok = await copyText(previewEl.value);
        showToast(ok ? 'Đã sao chép nội dung tin nhắn!' : 'Hãy chọn toàn bộ khung tin nhắn để sao chép.');
      });
    }

    if (form) {
      form.addEventListener('submit', async (e) => {
        e.preventDefault();
        if (errEl) errEl.textContent = '';

        const name = (nameInput.value || '').trim();
        const email = (emailInput.value || '').trim();
        const startDate = (dateInput.value || '').trim();
        const note = (noteInput.value || '').trim();
        const todayIso = getTodayVN().iso;

        if (!name || name.length > 60) {
          errEl.textContent = 'Vui lòng nhập họ tên (tối đa 60 ký tự).';
          nameInput.focus();
          return;
        }
        if (!email || email.length > 100 || !/^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(email)) {
          errEl.textContent = 'Vui lòng nhập đúng địa chỉ email để nhận mã QR eSIM.';
          emailInput.focus();
          return;
        }
        if (!startDate || startDate < todayIso) {
          errEl.textContent = 'Ngày bắt đầu dùng không được trước hôm nay.';
          dateInput.focus();
          return;
        }
        if (note.length > 200) {
          errEl.textContent = 'Ghi chú tối đa 200 ký tự.';
          noteInput.focus();
          return;
        }
        if (!esimCheck.checked) {
          errEl.textContent = 'Vui lòng xác nhận điện thoại của bạn có hỗ trợ eSIM.';
          esimCheck.focus();
          return;
        }

        const msg = buildOrderMessage({
          orderCode: orderState.orderCode,
          destination: orderState.destination,
          region: orderState.region,
          planLabel: orderState.planLabel,
          days: orderState.days,
          price: orderState.price,
          name,
          email,
          startDate,
          note,
          refCode: referral.getCode()
        });
        if (previewEl) previewEl.value = msg;

        const copied = await copyText(msg);
        showToast(
          copied
            ? 'Đã sao chép! Dán vào Zalo rồi bấm Gửi'
            : 'Mở Zalo và sao chép tin nhắn ở khung bên dưới rồi bấm Gửi'
        );
        global.open(ZALO_URL, '_blank', 'noopener,noreferrer');
      });
    }

    global.ESIMLinglingOpenOrder = openModal;
  }

  /* ---------- Module: Homepage Finder ---------- */
  function initHomeFinder() {
    const dataScript = document.getElementById('index-data');
    const form = document.getElementById('home-finder');
    if (!dataScript || !form) return;

    let destinations = [];
    try {
      const parsed = JSON.parse(dataScript.textContent);
      destinations = parsed.destinations || [];
    } catch (_) {
      return;
    }

    const searchInput = document.getElementById('finder-dest-input');
    const listEl = document.getElementById('finder-dest-list');
    const daysInput = document.getElementById('finder-days');
    const daysMinus = document.getElementById('days-minus');
    const daysPlus = document.getElementById('days-plus');
    const over30El = document.getElementById('days-over30');
    const destChips = form.querySelectorAll('[data-dest-chip]');
    const dayChips = form.querySelectorAll('[data-day-chip]');
    const useCards = form.querySelectorAll('[data-use-card]');
    const errEl = document.getElementById('finder-error');

    let selectedSlug = destinations[0] ? destinations[0].slug : 'nhat-ban';
    let selectedDays = 5;
    let selectedUse = 'vua';

    function setDestination(slug, displayName) {
      selectedSlug = slug;
      if (searchInput && displayName) searchInput.value = displayName;
      destChips.forEach((chip) => {
        const active = chip.getAttribute('data-dest-chip') === slug;
        chip.classList.toggle('is-active', active);
        chip.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      if (listEl) listEl.hidden = true;
      if (errEl) errEl.textContent = '';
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
    }

    function setUse(u) {
      selectedUse = u;
      useCards.forEach((card) => {
        const active = card.getAttribute('data-use-card') === u;
        card.classList.toggle('is-active', active);
        card.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
    }

    function filterDestinations(query) {
      const q = stripAccents(query);
      if (!q) return destinations;
      return destinations.filter((d) => {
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
        btn.addEventListener('click', () => setDestination(d.slug, d.name));
        li.appendChild(btn);
        listEl.appendChild(li);
      });
      listEl.hidden = false;
    }

    if (searchInput) {
      searchInput.addEventListener('focus', () => renderAutocomplete(filterDestinations(searchInput.value)));
      searchInput.addEventListener('input', () => {
        const matches = filterDestinations(searchInput.value);
        if (matches.length === 1) selectedSlug = matches[0].slug;
        else selectedSlug = '';
        renderAutocomplete(matches);
      });
      document.addEventListener('click', (e) => {
        if (listEl && !form.contains(e.target)) listEl.hidden = true;
      });
    }

    destChips.forEach((chip) => {
      chip.addEventListener('click', () => {
        const slug = chip.getAttribute('data-dest-chip');
        const found = destinations.find((d) => d.slug === slug);
        if (found) setDestination(found.slug, found.name);
      });
    });

    dayChips.forEach((chip) => {
      chip.addEventListener('click', () => setDays(chip.getAttribute('data-day-chip')));
    });

    if (daysMinus) daysMinus.addEventListener('click', () => setDays(Math.max(1, selectedDays - 1)));
    if (daysPlus) daysPlus.addEventListener('click', () => setDays(Math.min(60, selectedDays + 1)));
    if (daysInput) daysInput.addEventListener('input', () => setDays(daysInput.value));

    useCards.forEach((card) => {
      card.addEventListener('click', () => setUse(card.getAttribute('data-use-card')));
    });

    form.addEventListener('submit', (e) => {
      e.preventDefault();
      if (errEl) errEl.textContent = '';

      if (!selectedSlug && searchInput && searchInput.value.trim()) {
        const matches = filterDestinations(searchInput.value);
        if (matches.length > 0) selectedSlug = matches[0].slug;
      }
      if (!selectedSlug) {
        if (errEl) errEl.textContent = 'Vui lòng chọn điểm đến từ danh sách gợi ý bên dưới.';
        if (searchInput) searchInput.focus();
        return;
      }
      if (selectedDays > 30) {
        handleConsultZalo(`Chào eSIM Lingling, mình cần eSIM đi dài ngày (${selectedDays} ngày). Tư vấn giúp mình nhé!`);
        return;
      }
      const isFile = global.location && global.location.protocol === 'file:';
      const suffix = isFile ? 'index.html' : '';
      const target = `./esim-${selectedSlug}/${suffix}?days=${encodeURIComponent(selectedDays)}&use=${encodeURIComponent(selectedUse)}#goi-goi-y`;
      global.location.href = target;
    });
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
    const useCards = document.querySelectorAll('[data-dest-use-card]');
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
        url.searchParams.set('use', currentUse);
        if (destData.regions.length > 1) {
          url.searchParams.set('region', currentRegionId);
        }
        global.history.replaceState({}, '', url.toString());
      } catch (_) {
        // Ignore on file:// origins
      }
    }

    function renderRecommendations() {
      if (!recContainer) return;
      const region = getRegion();
      const result = recommendPlans(region, currentDays, currentUse);
      const useText = currentUse === 'it' ? 'Ít' : currentUse === 'nhieu' ? 'Nhiều' : 'Vừa';

      if (recSummaryEl) {
        recSummaryEl.textContent = `Gợi ý cho ${region.name} · ${currentDays} ngày · Mức dùng ${useText}`;
      }

      while (recContainer.firstChild) recContainer.removeChild(recContainer.firstChild);

      if (result.overMaxDays) {
        const box = document.createElement('div');
        box.className = 'callout callout--warn';
        const p = document.createElement('p');
        p.style.margin = '0 0 12px';
        p.textContent = result.message;
        const btn = document.createElement('button');
        btn.type = 'button';
        btn.className = 'btn btn-blue btn-sm';
        btn.textContent = 'Nhắn Zalo báo giá chuyến đi dài';
        btn.addEventListener('click', () => {
          handleConsultZalo(`Chào eSIM Lingling, mình cần eSIM ${region.name} cho chuyến đi ${currentDays} ngày.`);
        });
        box.appendChild(p);
        box.appendChild(btn);
        recContainer.appendChild(box);
        return;
      }

      if (result.message) {
        const notice = document.createElement('div');
        notice.className = 'callout callout--warn';
        notice.style.gridColumn = '1 / -1';
        notice.textContent = result.message;
        recContainer.appendChild(notice);
      }

      result.cards.forEach((card) => {
        const article = document.createElement('article');
        article.className = 'rec-card' + (card.tierKey === 'pho-bien' ? ' rec-card--popular' : '');

        const top = document.createElement('div');
        const badge = document.createElement('span');
        badge.className = 'rec-badge';
        badge.textContent = card.tier;

        const title = document.createElement('h3');
        title.className = 'rec-title';
        title.textContent = card.plan.label;

        const fam = document.createElement('p');
        fam.className = 'rec-family';
        fam.textContent =
          card.effectiveDays > card.requestedDays
            ? `${card.plan.family} · Áp dụng mốc ${card.effectiveDays} ngày`
            : `${card.plan.family} · ${card.effectiveDays} ngày`;

        top.appendChild(badge);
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

        const exp = document.createElement('p');
        exp.className = 'rec-explain';
        exp.textContent = card.explanation;

        const note = document.createElement('p');
        note.className = 'rec-note';
        note.textContent = card.note;

        const footer = document.createElement('div');
        footer.className = 'rec-footer';

        const orderBtn = document.createElement('button');
        orderBtn.type = 'button';
        orderBtn.className = 'btn btn-primary btn-block';
        orderBtn.textContent = 'Đặt qua Zalo';
        orderBtn.addEventListener('click', () => {
          if (global.ESIMLinglingOpenOrder) {
            global.ESIMLinglingOpenOrder({
              destination: destData.name,
              region: region.name,
              planLabel: card.plan.label,
              days: card.effectiveDays,
              price: card.price
            });
          }
        });

        const detailLink = document.createElement('a');
        detailLink.href = `#plan-${card.plan.id}`;
        detailLink.className = 'rec-detail-link';
        detailLink.textContent = 'Xem chi tiết gói trong bảng giá';

        footer.appendChild(orderBtn);
        footer.appendChild(detailLink);

        article.appendChild(top);
        article.appendChild(priceBox);
        article.appendChild(exp);
        article.appendChild(note);
        article.appendChild(footer);
        recContainer.appendChild(article);
      });
    }

    function updateControlsUI() {
      if (daysInput) daysInput.value = String(currentDays);
      if (over30El) over30El.hidden = currentDays <= 30;
      dayChips.forEach((c) => {
        const active = Number(c.getAttribute('data-dest-day-chip')) === currentDays;
        c.classList.toggle('is-active', active);
        c.setAttribute('aria-pressed', active ? 'true' : 'false');
      });
      useCards.forEach((c) => {
        const active = c.getAttribute('data-dest-use-card') === currentUse;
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
      renderRecommendations();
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

    useCards.forEach((c) => {
      c.addEventListener('click', () => {
        currentUse = c.getAttribute('data-dest-use-card');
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
      if (global.ESIMLinglingOpenOrder) {
        global.ESIMLinglingOpenOrder({
          destination: destData.name,
          region: btn.getAttribute('data-region-name') || getRegion().name,
          planLabel: btn.getAttribute('data-plan-label') || '',
          days: parseInt(btn.getAttribute('data-days'), 10) || 5,
          price: parseInt(btn.getAttribute('data-price'), 10) || 0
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

  function initCommonUI() {
    if (global.location && global.location.protocol === 'file:') {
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

    // Guide OS tabs (iPhone / Android)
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

  // Export pure helpers for unit testing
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
