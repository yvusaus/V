# VPS 专用（一键安装）

普通 VPS（非 Azure），Debian 12/13，root 运行。一条命令装完整套定版。

## 一键安装

在服务器 SSH 里粘贴这一条（代码框右上角有复制按钮）：

```bash
bash <(wget -qO- https://raw.githubusercontent.com/yvusaus/V/main/install-vps.sh)
```

自动装好：基础组件 → BBR + TCP 调优 → VLESS 节点（随机端口 20000–60000）→ `vps` 管理命令，最后自测并打印节点链接。不含 socat 保活（普通 VPS 没有 Azure 空闲超时，不需要）。

> 云厂商安全组记得放行装完打印的那个随机端口。

## 日常管理命令

查看节点链接：

```bash
vps link
```

查看服务状态：

```bash
vps status
```

重启节点：

```bash
vps restart
```

随机换端口 + 换密码并生成新链接（旧链接立即作废，记得安全组放行新端口）：

```bash
vps port
```

只换密码（UUID）并生成新链接：

```bash
vps passwd
```

查看节点日志：

```bash
vps log
```

检查配置：

```bash
vps check
```

更新 sing-box 到最新正式版（配置和链接不变，自动重启节点）：

```bash
vps update
```

只卸载节点（调优和基础组件都保留）：

```bash
vps uninstall
```
