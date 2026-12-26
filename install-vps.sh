#!/bin/bash
# VPS 专用 一键安装（定版）：基础组件 -> BBR+TCP调优(16MB) -> VLESS节点(随机端口20000-60000)
# -> vps管理命令 -> 自测。无 socat 保活（普通 VPS 不需要）。
set -e
export DEBIAN_FRONTEND=noninteractive
[ "$(id -u)" = "0" ] || { echo "请用 root 运行"; exit 1; }
echo "=== 1. 基础组件 ==="
apt update >/tmp/apt.log 2>&1 && apt install -y curl wget ca-certificates openssl python3 python3-cryptography iproute2 >>/tmp/apt.log 2>&1 && echo APT_OK
echo "=== 2. BBR + TCP调优 ==="
echo "net.core.default_qdisc=fq" > /etc/sysctl.d/99-bbr.conf
echo "net.ipv4.tcp_congestion_control=bbr" >> /etc/sysctl.d/99-bbr.conf
printf "net.core.rmem_max=16777216\nnet.core.wmem_max=16777216\nnet.ipv4.tcp_rmem=4096 87380 16777216\nnet.ipv4.tcp_wmem=4096 65536 16777216\nnet.ipv4.tcp_slow_start_after_idle=0\n" > /etc/sysctl.d/99-tcp-tune.conf
sysctl --system >/dev/null
sysctl net.core.default_qdisc net.ipv4.tcp_congestion_control
echo "=== 3. sing-box 节点（随机端口） ==="
curl -fsSL https://sing-box.app/install.sh | bash >/tmp/singbox-install.log 2>&1 || { tail -20 /tmp/singbox-install.log; exit 1; }
sing-box version | head -1
UUID=$(sing-box generate uuid)
KEYPAIR=$(sing-box generate reality-keypair)
PRIVATE_KEY=$(echo "$KEYPAIR" | awk -F': ' '/PrivateKey/{print $2}')
PUBLIC_KEY=$(echo "$KEYPAIR" | awk -F': ' '/PublicKey/{print $2}')
SHORT_ID=$(sing-box generate rand --hex 8)
PORT=$(( (RANDOM % 40001) + 20000 ))
while ss -ltn | grep -q ":$PORT "; do PORT=$(( (RANDOM % 40001) + 20000 )); done
PUBLIC_IP=$(curl -s -4 --max-time 10 ifconfig.me)
echo "随机端口: $PORT 公网IP: $PUBLIC_IP"
mkdir -p /etc/sing-box
cat > /etc/sing-box/config.json <<EOF
{
  "log": { "level": "info", "timestamp": true },
  "inbounds": [{
    "type": "vless", "tag": "vless-reality-in",
    "listen": "::", "listen_port": $PORT,
    "users": [{ "name": "primary", "uuid": "$UUID", "flow": "xtls-rprx-vision" }],
    "tls": { "enabled": true, "server_name": "azure.microsoft.com",
      "reality": { "enabled": true,
        "handshake": { "server": "azure.microsoft.com", "server_port": 443 },
        "private_key": "$PRIVATE_KEY", "short_id": ["$SHORT_ID"] } }
  }],
  "outbounds": [{ "type": "direct", "tag": "direct" }]
}
EOF
chown root:sing-box /etc/sing-box/config.json
chmod 640 /etc/sing-box/config.json
sing-box check -c /etc/sing-box/config.json && echo CONFIG_OK
systemctl enable sing-box
systemctl restart sing-box
echo "=== 5. 端到端自测（经公网IP） ==="
cat > /tmp/client-test.json <<EOF
{ "log": {"level":"error"},
  "inbounds": [{ "type":"mixed","tag":"in","listen":"127.0.0.1","listen_port":18080 }],
  "outbounds": [{ "type":"vless","tag":"out","server":"$PUBLIC_IP","server_port":$PORT,
    "uuid":"$UUID","flow":"xtls-rprx-vision","packet_encoding":"xudp",
    "tls":{"enabled":true,"server_name":"azure.microsoft.com",
      "utls":{"enabled":true,"fingerprint":"chrome"},
      "reality":{"enabled":true,"public_key":"$PUBLIC_KEY","short_id":"$SHORT_ID"}}} ] }
EOF
sing-box run -c /tmp/client-test.json >/tmp/client-test.log 2>&1 &
TEST_PID=$!
sleep 2
curl -sS -m 15 -x socks5h://127.0.0.1:18080 -o /dev/null -w "SELFTEST TCP cp: %{http_code}\n" http://cp.cloudflare.com/ || echo TCP_CP_FAILED
curl -sS -m 15 -x socks5h://127.0.0.1:18080 -o /dev/null -w "SELFTEST TCP google: %{http_code}\n" https://www.google.com/ || echo TCP_GOOGLE_FAILED
python3 - <<'PY'
import socket, struct
s=socket.create_connection(("127.0.0.1",18080),timeout=10)
s.sendall(b"\x05\x01\x00"); s.recv(2)
s.sendall(b"\x05\x03\x00\x01\x00\x00\x00\x00\x00\x00")
resp=s.recv(10)
relay=("127.0.0.1", struct.unpack(">H", resp[8:10])[0])
q=b"\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x07example\x03com\x00\x00\x01\x00\x01"
pkt=b"\x00\x00\x00\x01"+socket.inet_aton("8.8.8.8")+struct.pack(">H",53)+q
u=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); u.settimeout(10)
u.sendto(pkt,relay)
try:
    data,_=u.recvfrom(2048); print("SELFTEST UDP DNS reply bytes:",len(data))
except Exception as e:
    print("SELFTEST UDP FAILED:",e)
PY
kill $TEST_PID 2>/dev/null || true
rm -f /tmp/client-test.json /tmp/client-test.log /tmp/apt.log /tmp/singbox-install.log
FLAG=$(for u in https://ipinfo.io/country 'http://ip-api.com/line/?fields=countryCode'; do curl -s --max-time 5 "$u"; echo; done | python3 -c "import sys;cc=[l.strip().upper() for l in sys.stdin if len(l.strip())==2 and l.strip().isalpha()];print(''.join(chr(0x1F1E6+ord(c)-65) for c in cc[0]) if cc else 'VLESS+Reality')" 2>/dev/null)
[ -n "$FLAG" ] || FLAG='VLESS+Reality'
echo "LINK=vless://$UUID@$PUBLIC_IP:$PORT?encryption=none&security=reality&sni=azure.microsoft.com&fp=chrome&pbk=$PUBLIC_KEY&sid=$SHORT_ID&type=tcp&flow=xtls-rprx-vision&packetEncoding=xudp&allowInsecure=1#$FLAG"
cat > /usr/local/bin/vps <<'VPS_EOF'
#!/bin/bash
case "$1" in
  status|"")
    echo "=== 服务状态 ==="
    systemctl status sing-box --no-pager -l | head -30
    echo "=== 端口 ==="
    ss -ltnp | grep sing-box
    echo "=== BBR ==="
    sysctl net.core.default_qdisc net.ipv4.tcp_congestion_control
    ;;
  restart)
    systemctl restart sing-box
    sleep 2
    systemctl is-active sing-box
    ;;
  stop)
    systemctl stop sing-box
    echo stopped
    ;;
  start)
    systemctl start sing-box
    sleep 2
    systemctl is-active sing-box
    ;;
  log)
    journalctl -u sing-box -f --no-pager
    ;;
  check)
    sing-box check -c /etc/sing-box/config.json && echo CONFIG_OK
    sing-box version | head -1
    ;;
  config)
    cat /etc/sing-box/config.json
    ;;
  link)
    python3 - <<'PY'
import json, base64, subprocess
from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey
from cryptography.hazmat.primitives import serialization
c=json.load(open('/etc/sing-box/config.json'))
ib=c['inbounds'][0]; u=ib['users'][0]['uuid']; r=ib['tls']['reality']
priv=base64.urlsafe_b64decode(r['private_key']+'==')
pub=X25519PrivateKey.from_private_bytes(priv).public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
pbk=base64.urlsafe_b64encode(pub).decode().rstrip('=')
sid=r['short_id'][0]; sni=ib['tls']['server_name']; port=ib['listen_port']
ip=subprocess.check_output(['curl','-s','-4','--max-time','5','ifconfig.me']).decode().strip()
name='VLESS+Reality'
for _url in ('https://ipinfo.io/country','http://ip-api.com/line/?fields=countryCode'):
    try:
        cc=subprocess.check_output(['curl','-s','--max-time','5',_url]).decode().strip().upper()
        if len(cc)==2 and cc.isalpha():
            name=''.join(chr(0x1F1E6+ord(ch)-65) for ch in cc)
            break
    except Exception:
        pass
print(f"vless://{u}@{ip}:{port}?encryption=none&security=reality&sni={sni}&fp=chrome&pbk={pbk}&sid={sid}&type=tcp&flow=xtls-rprx-vision&packetEncoding=xudp&allowInsecure=1#{name}")
PY
    ;;
  passwd|uuid)
    cp /etc/sing-box/config.json /etc/sing-box/config.json.bak
    python3 - <<'PY'
import json, uuid
p='/etc/sing-box/config.json'; c=json.load(open(p))
c['inbounds'][0]['users'][0]['uuid']=str(uuid.uuid4())
json.dump(c,open(p,'w'),indent=2)
print('UUID changed')
PY
    chown root:sing-box /etc/sing-box/config.json; chmod 640 /etc/sing-box/config.json
    sing-box check -c /etc/sing-box/config.json && systemctl restart sing-box && sleep 2 && systemctl is-active sing-box
    echo "新链接："
    "$0" link
    ;;
  port)
    NEW_PORT=$(( (RANDOM % 40001) + 20000 ))
    while ss -ltn | grep -q ":$NEW_PORT "; do NEW_PORT=$(( (RANDOM % 40001) + 20000 )); done
    cp /etc/sing-box/config.json /etc/sing-box/config.json.bak
    NEW_PORT="$NEW_PORT" python3 - <<'PYEOF'
import json, os, uuid
p='/etc/sing-box/config.json'; c=json.load(open(p))
c['inbounds'][0]['listen_port']=int(os.environ['NEW_PORT'])
c['inbounds'][0]['users'][0]['uuid']=str(uuid.uuid4())
json.dump(c,open(p,'w'),indent=2)
print('Port and UUID changed, new port:', os.environ['NEW_PORT'])
PYEOF
    chown root:sing-box /etc/sing-box/config.json; chmod 640 /etc/sing-box/config.json
    sing-box check -c /etc/sing-box/config.json && systemctl restart sing-box && sleep 2 && systemctl is-active sing-box
    echo "提醒：云厂商后台防火墙/安全组放行新端口 $NEW_PORT，旧链接作废。新链接："
    "$0" link
    ;;
  update)
    echo "当前版本: $(sing-box version | head -1)"
    rm -rf /tmp/sing-box-backup
    cp -a /etc/sing-box /tmp/sing-box-backup 2>/dev/null || true
    curl -fsSL https://sing-box.app/install.sh | sh
    rm -rf /etc/sing-box
    cp -a /tmp/sing-box-backup /etc/sing-box 2>/dev/null || true
    sing-box check -c /etc/sing-box/config.json && echo CONFIG_OK
    systemctl restart sing-box
    sleep 2
    systemctl is-active sing-box
    echo "更新后版本: $(sing-box version | head -1)"
    ;;
  uninstall)
    systemctl disable --now sing-box 2>/dev/null || true
    rm -rf /etc/sing-box /tmp/sing-box-backup
    rm -f "$(command -v sing-box 2>/dev/null)" /usr/local/bin/vps
    systemctl daemon-reload
    echo "节点已卸载（调优/基础组件保留）"
    ;;
  *)
    echo "用法: vps [status|restart|start|stop|log|check|config|link|passwd|port（随机换端口+换密码）|update|uninstall]"
    ;;
esac
VPS_EOF
chmod +x /usr/local/bin/vps
echo "管理命令: vps [status|restart|log|check|link|passwd|port|update|uninstall]"
echo ALL_DONE
