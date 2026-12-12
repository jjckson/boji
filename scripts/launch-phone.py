"""Pair a development iPhone using a short-lived code, never a long-lived app token in launch arguments."""
from pathlib import Path
import urllib.request, json, subprocess, os, socket
import sys

project = Path(__file__).resolve().parents[1]
data_root = Path(os.environ.get("BOJI_DATA_DIR", str(Path.home() / "Library/Application Support/Boji/data")))
base = os.environ.get("BOJI_SERVICE_URL", "http://127.0.0.1:8787")
owner = json.loads((data_root / "owner.secret.json").read_text())
request = urllib.request.Request(base + "/v1/pairing", data=json.dumps({"name":"我的 iPhone", "role":"owner"}).encode(),
                                 headers={"Authorization":"Bearer " + owner["token"], "Content-Type":"application/json"}, method="POST")
pair = json.loads(urllib.request.urlopen(request).read())
host = subprocess.check_output(["/usr/sbin/scutil","--get","LocalHostName"], text=True).strip()
phone_base = os.environ.get("BOJI_PHONE_URL", "http://" + host + ".local:8787")
receipt = project / "validation/phone-pair.secret.json"
receipt.write_text(json.dumps({"baseURL":phone_base, **pair}))
receipt.chmod(0o600)
args = ["/usr/bin/xcrun","devicectl","device","process","launch","--device","FEF430F9-186B-5C2A-BF53-11CCF804BCDD",
        "--terminate-existing","--json-output",str(project / "validation/device-launch.json"),
        "com.jakksey.boji.fitness","--","-bojiServiceURL",phone_base,"-bojiPairCode",pair["code"]]
if "--console" in sys.argv: args.insert(args.index("com.jakksey.boji.fitness"), "--console")
subprocess.run(args,check=True)
print("iPhone 已启动波吉，正在连接本地资料服务。")
