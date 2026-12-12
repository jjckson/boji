export const repo = 'https://github.com/jjckson/boji';
export const waitlist = 'mailto:hello@getboji.com?subject=Boji%20TestFlight';
export function locale(path: string) {
  const zh = path.startsWith('/zh/');
  const t = (english: string, chinese: string) => (zh ? chinese : english);
  const url = (page = '') => (zh ? '/zh/' : '/') + (page ? page + '/' : '');
  return { zh, t, url };
}
