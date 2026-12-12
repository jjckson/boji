import { execFileSync } from 'node:child_process';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
// Selected, already verified host. No password, private key contents or existing
// subscription configuration are included in deployment output.
const sshRoot=resolve(process.env.HOME!,'.ssh');
const sshHost=process.env.BOJI_PUBLIC_SSH_HOST;
const publicDomain=process.env.BOJI_PUBLIC_DOMAIN;
const nginxSite=process.env.BOJI_PUBLIC_NGINX_SITE??'/etc/nginx/sites-available/boji';
const adminKey=process.env.BOJI_PUBLIC_ADMIN_KEY?resolve(process.env.BOJI_PUBLIC_ADMIN_KEY):'';
const knownHosts=resolve(process.env.BOJI_PUBLIC_KNOWN_HOSTS??resolve(sshRoot,'boji_public_known_hosts'));
const tunnelKey=resolve(process.env.BOJI_PUBLIC_SSH_KEY??resolve(sshRoot,'boji_tunnel_ed25519'));
if(!sshHost||!publicDomain||!adminKey){
  throw new Error('请先设置环境变量 BOJI_PUBLIC_SSH_HOST、BOJI_PUBLIC_DOMAIN 与 BOJI_PUBLIC_ADMIN_KEY。');
}
const pub=readFileSync(tunnelKey+'.pub','utf8').trim();
if(!pub.startsWith('ssh-ed25519 '))throw new Error('需要独立的波吉 SSH 公钥。');
const program=`from pathlib import Path
import subprocess,datetime,shutil,json
pub=json.loads(${JSON.stringify(JSON.stringify(pub))})
domain=json.loads(${JSON.stringify(JSON.stringify(publicDomain))})
site_path=json.loads(${JSON.stringify(JSON.stringify(nginxSite))})
backup=Path('/var/backups/boji-'+datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
backup.mkdir(mode=0o700,parents=True)
config=Path(site_path)
original=config.read_text()
assert original.count('listen 127.0.0.1:8080;')==1,'Existing proxy layout changed; inspect before deploying'
shutil.copy2(config,backup/config.name)
snippet=Path('/etc/nginx/snippets/boji-public.conf')
if snippet.exists():shutil.copy2(snippet,backup/'boji-public.conf')
snippet.write_text(f'''location ^~ /boji/ {{
    proxy_pass http://127.0.0.1:18788;
    proxy_set_header Host {domain};
    proxy_set_header X-Forwarded-For $remote_addr;
    proxy_set_header X-Forwarded-Proto https;
    proxy_read_timeout 60s;
    client_max_body_size 25m;
    access_log off;
}}
location ^~ /.well-known/oauth-protected-resource/boji/ {{
    proxy_pass http://127.0.0.1:18788;
    proxy_set_header Host {domain};
    access_log off;
}}
location = /.well-known/oauth-authorization-server/boji {{
    proxy_pass http://127.0.0.1:18788;
    proxy_set_header Host {domain};
    access_log off;
}}
''')
line='include /etc/nginx/snippets/boji-public.conf;'
if line not in original:config.write_text(original.replace('listen 127.0.0.1:8080;','listen 127.0.0.1:8080;\\n '+line,1))
try:subprocess.run(['nginx','-t'],check=True,capture_output=True)
except Exception:
    config.write_text(original)
    if (backup/'boji-public.conf').exists():shutil.copy2(backup/'boji-public.conf',snippet)
    else:snippet.unlink(missing_ok=True)
    raise
user='boji-tunnel'
if subprocess.run(['id',user],capture_output=True).returncode:subprocess.run(['useradd','--create-home','--shell','/usr/sbin/nologin',user],check=True)
# Match applies only to this account, leaving existing tunnels untouched.
sshconfig=Path('/etc/ssh/sshd_config.d/91-boji-tunnel.conf')
oldssh=sshconfig.read_text() if sshconfig.exists() else None
if sshconfig.exists():shutil.copy2(sshconfig,backup/sshconfig.name)
sshconfig.write_text('''Match User boji-tunnel
    PasswordAuthentication no
    AuthenticationMethods publickey
    AllowTcpForwarding remote
    PermitListen 127.0.0.1:18788
    PermitOpen none
    GatewayPorts no
    AllowAgentForwarding no
    X11Forwarding no
    PermitTTY no
    MaxSessions 0
Match all
''')
directory=Path('/home/boji-tunnel/.ssh');directory.mkdir(mode=0o700,exist_ok=True)
authorized=directory/'authorized_keys'
if authorized.exists():shutil.copy2(authorized,backup/'authorized_keys')
authorized.write_text('restrict,port-forwarding,permitlisten="127.0.0.1:18788" '+pub+'\\n');authorized.chmod(0o600)
subprocess.run(['chown','-R','boji-tunnel:boji-tunnel',str(directory)],check=True)
try:
    subprocess.run(['/usr/sbin/sshd','-t'],check=True)
    subprocess.run(['systemctl','reload','ssh'],check=True)
    subprocess.run(['systemctl','reload','nginx'],check=True)
except Exception:
    if (backup/'authorized_keys').exists():shutil.copy2(backup/'authorized_keys',authorized)
    else:authorized.unlink(missing_ok=True)
    if oldssh is None:sshconfig.unlink(missing_ok=True)
    else:sshconfig.write_text(oldssh)
    config.write_text(original)
    if (backup/'boji-public.conf').exists():shutil.copy2(backup/'boji-public.conf',snippet)
    else:snippet.unlink(missing_ok=True)
    subprocess.run(['systemctl','reload','ssh'],check=False)
    subprocess.run(['systemctl','reload','nginx'],check=False)
    raise
print(json.dumps({'ok':True,'backup':str(backup),'publicURL':f'https://{domain}/boji/mcp','loopbackPort':18788}))
`;
const output=execFileSync('/usr/bin/ssh',['-i',adminKey,'-o','IdentitiesOnly=yes','-o','BatchMode=yes','-o','StrictHostKeyChecking=yes','-o','UserKnownHostsFile='+knownHosts,'-o','ConnectTimeout=10','root@'+sshHost,'python3 -'],{input:program,encoding:'utf8',timeout:30000});
console.log(output.trim());
