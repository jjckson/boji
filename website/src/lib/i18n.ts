export const repo = 'https://github.com/jjckson/boji';
export const testFlight = 'https://testflight.apple.com/join/88MrNG31';
export const waitlist = '#waitlist';
export function locale(path: string) {
  const zh = path.startsWith('/zh/');
  const t = (english: string, chinese: string) => (zh ? chinese : english);
  const url = (page = '') => (zh ? '/zh/' : '/') + (page ? page + '/' : '');
  return { zh, t, url };
}
