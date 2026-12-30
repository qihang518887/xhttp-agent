# xhttp-agent

XHTTP的大厦已经建成，只有几朵乌云

## 使用方法

适用于 Debian、Ubuntu、CentOS 和 Alpine。下载后运行：

```sh
wget -O install.sh https://raw.githubusercontent.com/qihang518887/xhttp-agent/main/install.sh && sh install.sh
```

也可以使用 curl（Alpine 未安装时先执行 `apk add --no-cache curl`）：

```sh
curl -L -o install.sh https://raw.githubusercontent.com/qihang518887/xhttp-agent/main/install.sh && sh install.sh
```

安装时选择 `1.安装`，再输入 `1`（H3 直连）、`2`（CDN）或 `1,2`（同时安装）。确认提示中输入 `y` 或 `Y` 表示同意，回车采用提示中的默认值。安装后运行 `xasma` 重新打开菜单。

## 特色

### H3 直连

- 使用 VLESS + XHTTP over TLS，通过 QUIC/UDP 直连服务器。
- 可设置目标速度；非 `0` 时在 H3 inbound 启用 Xray `force-brutal`，填 `0` 则不启用。

### CDN 接入

- 客户端可用 H3 连接 CDN 边缘节点，再由 CDN 通过 H2/TLS 回源。
- 同时生成 H2、H3 两种 CDN 节点，可按网络环境选择。
- 将证书域名接入所选 CDN，并配置 HTTPS 回源。SNI 和 Host 使用证书域名。

### 管理功能

- 安装完成后自动发布 Mihomo 订阅，本机 HTTPS 校验通过后显示链接。可手动输入 UUID，回车随机生成。迁移时保持 UUID、证书域名和订阅端口相同即可沿用原链接。
- 重装在依赖、证书和核心准备好后移除旧发布内容，随后重新生成。非默认订阅端口可选择沿用，回车恢复 `8443`。已添加的远端地址仍参与合并。
- 主菜单输入 `2` 进入订阅，再输入以下编号：
  - `1` 查看订阅：已有文件只校验并显示链接，不拉取远端。首次没有文件时自动生成。
  - `2` 管理远端订阅：添加 Mihomo 地址（`/s/clashMeta/`）在发布成功后保存；移除立即保存，即使其他远端失效也可逐条删除。旧 `/s/default/` 地址会提示跳过，可手动移除。
  - `3` 修改订阅端口。
  - `4` 更新订阅：重新生成节点并拉取远端。拉取失败不替换线上文件；排除故障后可重试。
- `3` 检查证书，脚本只为托管证书续期。`4` 管理核心和日志，升级或回退前会用候选核心检查原配置。`5` 更新脚本后重新运行 `xasma`，不需要重装。

## 注意事项

- H3 直连使用 QUIC/UDP；除了服务器系统防火墙，还需在云厂商安全组放行所选 UDP 端口。
- 不限定 CDN 厂商或端口列表。XHTTP 公网端口可手填，回车随机选择 `10000–30000`。按实际 CDN 配置确认对外监听和回源端口可达。
- 优选地址只用于连接 CDN 边缘；SNI 和 Host 始终使用证书域名。
- VLESS + XHTTP 节点需要启用 TLS。若订阅转换后显示 `tls: false`，需检查转换器生成的客户端配置。
- 请先下载到文件，再用 `sh install.sh` 运行；不要把下载内容直接 pipe 给 `sh`。Alpine 上脚本会处理 Bash 启动。
- Mihomo HTTPS 订阅默认使用 `8443/tcp`，不要与 CDN 回源共用同一 TCP 端口。还需在云厂商安全组放行实际订阅端口。
- HTTPS 订阅链接使用原版同类的每用户哈希路径作为访问凭证，请妥善保管；任何获得链接的人都能下载对应 YAML。

## 致谢

感谢 [mack-a/v2ray-agent](https://github.com/mack-a/v2ray-agent) 项目提供的原始脚本与思路。本项目基于该项目改造，谨致谢意。
