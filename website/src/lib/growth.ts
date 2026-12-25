import config from '../data/growth.json';
import { trackGaEvent } from './ga4';

type EventName = keyof typeof config.events;
type Campaign = { source: string; asset: string };
type Session = Campaign & { day: string; seen: string[] };
const key = 'boji.launch.1';
const has = (items: object, value: string) => Object.prototype.hasOwnProperty.call(items, value);

function referrer() {
  if (!document.referrer) return 'direct';
  try {
    const host = new URL(document.referrer).hostname;
    if (host === location.hostname) return 'direct';
    const sites: Record<string,string> = {
      'x.com':'x', 'twitter.com':'x', 't.co':'x', 'reddit.com':'reddit',
      'github.com':'github', 'xiaohongshu.com':'xiaohongshu', 'xhslink.com':'xiaohongshu',
      'okjike.com':'jike', 'youtube.com':'youtube', 'instagram.com':'instagram',
      'bilibili.com':'bilibili', 'producthunt.com':'producthunt', 'tiktok.com':'tiktok',
      'news.ycombinator.com':'hackernews', 'v2ex.com':'v2ex', 'douyin.com':'douyin',
      'zhihu.com':'zhihu', 'discord.com':'discord', 'discordapp.com':'discord',
      'google.com':'search', 'bing.com':'search', 'baidu.com':'search', 'duckduckgo.com':'search'
    };
    for (const [suffix, source] of Object.entries(sites)) {
      if (host === suffix || host.endsWith('.'+suffix)) return source;
    }
  } catch { return 'direct' }
  return 'other';
}

// Anonymous tab-day counters. Never send raw URLs, free text or a visitor ID.
function session(): Session | null {
  if (location.hostname !== 'getboji.com' || location.protocol !== 'https:' ||
      navigator.doNotTrack === '1' || (navigator as Navigator & {globalPrivacyControl?:boolean}).globalPrivacyControl) return null;
  try {
    const day = new Date(Date.now() + 8*3600000).toISOString().slice(0,10);
    const stored = JSON.parse(sessionStorage.getItem(key) || 'null');
    if (stored?.day === day && has(config.sources,stored.source) && has(config.assets,stored.asset)
        && Array.isArray(stored.seen)) return stored;
    const query = new URLSearchParams(location.search);
    const source = (query.get('utm_source') || '').toLowerCase();
    const asset = (query.get('utm_content') || '').toLowerCase();
    const initial = { day, seen:[], source:has(config.sources,source)?source:referrer(), asset:has(config.assets,asset)?asset:'none' };
    sessionStorage.setItem(key,JSON.stringify(initial));
    return initial;
  } catch { return null }
}

export function attribution(): Partial<Campaign> {
  const s = session();
  return s ? {source:s.source, asset:s.asset} : {};
}

export function measure(event: EventName, agent='', issue='') {
  const s = session();
  if (!s || (agent && !has(config.agents,agent)) || (issue && !has(config.issues,issue))) return;
  const label = agent ? event+'-'+agent : event;
  if (s.seen.includes(label)) return;
  if (event !== 'visit' && !s.seen.includes('visit')) {
    measure('visit');
    s.seen.push('visit');
  }
  trackGaEvent(event);
  try {
    s.seen.push(label);
    sessionStorage.setItem(key,JSON.stringify(s));
    void fetch('/api/growth',{method:'POST',headers:{'Content-Type':'application/json'},
      credentials:'omit', referrerPolicy:'no-referrer',keepalive:true,
      body:JSON.stringify({event,agent,issue,source:s.source,asset:s.asset})})
      .then(r=>{
        if(r.ok)return;
        try {
          const current=session();
          if(current?.day===s.day) {
            current.seen=current.seen.filter(v=>v!==label);
            sessionStorage.setItem(key,JSON.stringify(current));
          }
        }catch{ /* Never block the site when storage is disabled. */ }
      }).catch(()=>{ /* Lost acknowledgement may still have been counted. */ });
  } catch { /* Measurement is optional. */ }
}

export function visit() {
  if (document.visibilityState === 'visible') measure('visit');
  document.addEventListener('visibilitychange',()=>{
    if (document.visibilityState === 'visible') measure('visit');
  });
}
