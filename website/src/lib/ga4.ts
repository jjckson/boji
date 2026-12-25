import config from '../data/growth.json';

const RAW_GA4_ID: unknown = import.meta.env.PUBLIC_GA4_ID;
export const GA4_ID =
  typeof RAW_GA4_ID === 'string' && /^G-[A-Z0-9]{10}$/.test(RAW_GA4_ID) ? RAW_GA4_ID : '';

const ALLOWED_PATHS = new Set([
  '/',
  '/zh/',
  '/docs',
  '/docs/',
  '/start',
  '/start/',
  '/privacy',
  '/privacy/',
  '/story',
  '/story/',
  '/skills',
  '/skills/',
  '/security',
  '/security/',
  '/zh/docs',
  '/zh/docs/',
  '/zh/start',
  '/zh/start/',
  '/zh/privacy',
  '/zh/privacy/',
  '/zh/story',
  '/zh/story/',
  '/zh/skills',
  '/zh/skills/',
  '/zh/security',
  '/zh/security/',
]);

const EVENT_MAP: Record<string, string> = {
  sent: 'generate_lead',
  film: 'film',
  demo: 'demo',
  finish: 'finish',
  guide: 'guide',
  open: 'open',
};

const CONSENT_KEY = 'boji.ga4.consent.1';
type Consent = 'granted' | 'denied';
type CampaignInput = { source?: string; asset?: string };
type GtagFn = (...args: unknown[]) => void;
type GaWindow = Window & {
  dataLayer?: unknown[];
  gtag?: GtagFn;
  doNotTrack?: string;
};

const has = (items: object, value: string) => Object.prototype.hasOwnProperty.call(items, value);

let initialized = false;
let started = false;
let active = false;
let pageViewSent = false;
let gtagFn: GtagFn | null = null;
let memoryConsent: Consent | null = null;

export function isAllowedPath(pathname: string): boolean {
  return ALLOWED_PATHS.has(pathname);
}

function isAllowedOrigin(): boolean {
  return (
    location.protocol === 'https:' &&
    location.hostname === 'getboji.com' &&
    location.origin === 'https://getboji.com'
  );
}

function hasPrivacySignal(): boolean {
  const nav = navigator as Navigator & {
    globalPrivacyControl?: boolean;
    msDoNotTrack?: string;
  };
  const win = window as GaWindow;
  return (
    nav.doNotTrack === '1' ||
    nav.doNotTrack === 'yes' ||
    win.doNotTrack === '1' ||
    nav.msDoNotTrack === '1' ||
    nav.globalPrivacyControl === true
  );
}

function isEligible(): boolean {
  return (
    Boolean(GA4_ID) &&
    typeof window !== 'undefined' &&
    isAllowedOrigin() &&
    isAllowedPath(location.pathname) &&
    (() => {
      const allowedHashes = new Set([
        '#waitlist',
        '#sample',
        '#connect',
        '#film',
        '#next-set',
        '#install',
        '#demo',
        '#top',
        '#main',
        '#main-content',
        '#content',
        '#overview',
        '#features',
        '#how-it-works',
        '#agents',
        '#mcp',
        '#privacy',
        '#analytics',
        '#cookies',
        '#faq',
        '#contact'
      ]);
      if (location.hash && !allowedHashes.has(location.hash)) return false;
      let ok = true;
      const seen = new Set<string>();
      new URLSearchParams(location.search).forEach((v, k) => {
        if (!ok || seen.has(k)) {
          ok = false;
          return;
        }
        seen.add(k);
        if (k === 'utm_source') ok = Boolean(v) && has(config.sources, v);
        else if (k === 'utm_content') ok = Boolean(v) && has(config.assets, v);
        else if (k === 'agent') ok = Boolean(v) && has(config.agents, v);
        else if (k === 'mode') ok = v === 'demo' || v === 'personal';
        else ok = false;
      });
      return ok;
    })() &&
    !hasPrivacySignal()
  );
}

function sanitizedLocation(): string {
  return 'https://getboji.com' + location.pathname;
}

function readConsent(): Consent | null {
  try {
    const value = localStorage.getItem(CONSENT_KEY);
    if (value === 'granted' || value === 'denied') return value;
  } catch {
    // Fall back to in-memory choice if storage is unavailable.
  }
  return memoryConsent;
}

function writeConsent(value: Consent): void {
  memoryConsent = value;
  try {
    localStorage.setItem(CONSENT_KEY, value);
  } catch {
    // Never block navigation when storage is disabled.
  }
}

function sanitizeCampaign(input?: CampaignInput): Record<string, string> {
  const params: Record<string, string> = {};
  let source = typeof input?.source === 'string' ? input.source : '';
  let asset = typeof input?.asset === 'string' ? input.asset : '';
  if (!source && !asset) {
    try {
      const query = new URLSearchParams(location.search);
      source = (query.get('utm_source') || '').toLowerCase();
      asset = (query.get('utm_content') || '').toLowerCase();
    } catch {
      return params;
    }
  }
  if (source && source !== 'direct' && has(config.sources, source)) {
    params.campaign_source = source;
  }
  if (asset && asset !== 'none' && has(config.assets, asset)) {
    params.campaign_content = asset;
  }
  return params;
}

function clearGaCookies(): void {
  try {
    const names = document.cookie
      .split(';')
      .map((entry) => entry.trim().split('=')[0])
      .filter((name) => name === '_ga' || name.startsWith('_ga_'));
    const domains = ['', 'getboji.com', '.getboji.com'];
    for (const name of names) {
      for (const domain of domains) {
        const suffix = domain ? `; domain=${domain}` : '';
        document.cookie = `${name}=; expires=Thu, 01 Jan 1970 00:00:00 GMT; path=/${suffix}; SameSite=Lax; Secure`;
      }
    }
  } catch {
    // Ignore cookie access errors.
  }
}

function disableGa4(): void {
  active = false;
  gtagFn = null;
  if (GA4_ID) {
    (window as unknown as Record<string, unknown>)[`ga-disable-${GA4_ID}`] = true;
  }
  clearGaCookies();
}

function startGa4(campaignInput?: CampaignInput): void {
  if (started || !isEligible() || readConsent() !== 'granted') return;
  started = true;
  const win = window as GaWindow;
  const dataLayer = (win.dataLayer = win.dataLayer || []);
  function gtag(..._args: unknown[]) {
    dataLayer.push(arguments);
  }
  win.gtag = gtag;
  gtagFn = gtag;
  active = true;

  const page_location = sanitizedLocation();
  const campaign = sanitizeCampaign(campaignInput);

  gtag('consent', 'default', {
    analytics_storage: 'granted',
    ad_storage: 'denied',
    ad_user_data: 'denied',
    ad_personalization: 'denied',
  });
  gtag('set', 'allow_google_signals', false);
  gtag('set', 'allow_ad_personalization_signals', false);
  gtag('set', 'allow_enhanced_conversions', false);
  gtag('set', 'restricted_data_processing', true);
  // Set the defaults before initialization so Google cannot fall back to the raw URL or referrer.
  gtag('set', { send_page_view: false, page_location, page_referrer: '', ...campaign });
  gtag('js', new Date());
  gtag('config', GA4_ID, {
    send_page_view: false,
    allow_google_signals: false,
    allow_ad_personalization_signals: false,
    allow_enhanced_conversions: false,
    restricted_data_processing: true,
    cookie_flags: 'SameSite=Lax;Secure',
    page_location,
    page_referrer: '',
    ...campaign,
  });

  if (!pageViewSent) {
    pageViewSent = true;
    gtag('event', 'page_view', {
      page_location,
      page_referrer: '',
      ...campaign,
    });
  }

  if (!document.querySelector('script[data-boji-ga4]')) {
    const script = document.createElement('script');
    script.async = true;
    script.referrerPolicy = 'no-referrer';
    script.dataset.bojiGa4 = '1';
    script.src = `https://www.googletagmanager.com/gtag/js?id=${GA4_ID}`;
    document.head.appendChild(script);
  }
}

export function initGa4(campaignInput?: CampaignInput): void {
  if (initialized) return;
  initialized = true;
  if (!isEligible()) return;

  const banner = document.querySelector<HTMLElement>('#ga-banner');
  const manage = document.querySelector<HTMLButtonElement>('#ga-manage');
  const buttons = banner
    ? Array.from(banner.querySelectorAll<HTMLButtonElement>('[data-ga-choice]'))
    : [];

  const syncPressed = () => {
    const current = readConsent();
    for (const btn of buttons) {
      if (current === null) {
        btn.removeAttribute('aria-pressed');
      } else {
        btn.setAttribute('aria-pressed', String(btn.dataset.gaChoice === current));
      }
    }
  };

  const showBanner = (focusFirst: boolean) => {
    if (!banner) return;
    syncPressed();
    banner.hidden = false;
    manage?.setAttribute('aria-expanded', 'true');
    if (focusFirst) buttons[0]?.focus();
  };

  const hideBanner = () => {
    if (!banner) return;
    banner.hidden = true;
    manage?.setAttribute('aria-expanded', 'false');
  };

  if (manage) {
    manage.hidden = false;
    manage.addEventListener('click', () => {
      if (!banner) return;
      if (banner.hidden) {
        showBanner(true);
      } else if (readConsent() !== null) {
        hideBanner();
      }
    });
  }

  document.addEventListener('keydown', (event) => {
    if (event.key === 'Escape' && banner && !banner.hidden && readConsent() !== null) {
      hideBanner();
      manage?.focus();
    }
  });

  for (const btn of buttons) {
    btn.addEventListener('click', () => {
      const choice = btn.dataset.gaChoice;
      if (choice !== 'granted' && choice !== 'denied') return;
      const previous = readConsent();
      writeConsent(choice);
      if (choice === 'denied') {
        if (previous === 'granted' || active) {
          disableGa4();
          location.reload();
          return;
        }
        hideBanner();
        return;
      }
      if (previous === 'denied') {
        location.reload();
        return;
      }
      hideBanner();
      if (previous === null) {
        startGa4(campaignInput);
      }
    });
  }

  const syncWithdrawal = () => {
    if (!active || readConsent() === 'granted') return;
    disableGa4();
    active = false;
    location.reload();
  };
  window.addEventListener('storage', (event) => {
    if (event.key === null || event.key === CONSENT_KEY) syncWithdrawal();
  });
  window.addEventListener('pageshow', (event) => {
    if (event.persisted) syncWithdrawal();
  });
  document.addEventListener('visibilitychange', () => {
    if (document.visibilityState === 'visible') syncWithdrawal();
  });
  const existing = readConsent();
  if (existing === 'granted') {
    startGa4(campaignInput);
  } else if (existing === null) {
    showBanner(false);
  }
}

export function trackGaEvent(event: string): void {
  if (!active || !gtagFn || !isEligible() || readConsent() !== 'granted') return;
  if (!has(EVENT_MAP, event)) return;
  gtagFn('event', EVENT_MAP[event], {
    page_location: sanitizedLocation(),
    page_referrer: '',
  });
}
