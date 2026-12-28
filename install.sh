#!/bin/sh

if [ -z "${BASH_VERSION:-}" ]; then
    if ! command -v bash >/dev/null 2>&1; then
        if [ -f /etc/alpine-release ]; then
            apk add --no-cache bash || exit 1
        else
            echo "bash is required to run this script" >&2
            exit 1
        fi
    fi
    exec bash "$0" "$@"
fi

# 检测区
# -------------------------------------------------------------
# 检查系统
export LANG=en_US.UTF-8

echoContent() {
    case $1 in
    # 红色
    "red")
        # shellcheck disable=SC2154
        ${echoType} "\033[31m${printN}$2 \033[0m"
        ;;
        # 天蓝色
    "skyBlue")
        ${echoType} "\033[1;36m${printN}$2 \033[0m"
        ;;
        # 绿色
    "green")
        ${echoType} "\033[32m${printN}$2 \033[0m"
        ;;
        # 白色
    "brightPurple")
        ${echoType} "\033[95m${printN}$2 \033[0m"
        ;;
    "brightGreen")
        ${echoType} "\033[92m${printN}$2 \033[0m"
        ;;
    "gold")
        ${echoType} "\033[93m${printN}$2 \033[0m"
        ;;
    "blue")
        ${echoType} "\033[94m${printN}$2 \033[0m"
        ;;
    "gray")
        ${echoType} "\033[90m${printN}$2 \033[0m"
        ;;
    "white")
        ${echoType} "\033[37m${printN}$2 \033[0m"
        ;;
    "magenta")
        ${echoType} "\033[31m${printN}$2 \033[0m"
        ;;
        # 黄色
    "yellow")
        ${echoType} "\033[33m${printN}$2 \033[0m"
        ;;
    esac
}
# 检查SELinux状态
checkCentosSELinux() {
    if command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" == "Enforcing" ]; then
        echoContent yellow "# 注意事项"
        echoContent yellow "检测到SELinux已开启，请手动关闭，教程如下"
        echoContent yellow "https://www.v2ray-agent.com/archives/1684115970026#centos-%E5%85%B3%E9%97%ADselinux"
        return 1
    fi
}
checkSystem() {
    if [[ -f /etc/redhat-release ]] || grep -qi centos /proc/version; then
        mkdir -p /etc/yum.repos.d

        release="centos"
        installType='yum -y install'
        checkCentosSELinux || return 1
    elif [[ -f /etc/alpine-release ]] || grep -qi alpine /etc/issue /proc/version 2>/dev/null; then
        release="alpine"
        installType='apk add'
        upgrade="apk update"
    elif { [[ -f "/etc/issue" ]] && grep -qi "debian" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "debian" /proc/version; } || { [[ -f "/etc/os-release" ]] && grep -qE '^ID="?debian"?$' /etc/os-release; }; then
        release="debian"
        installType='apt -y install'
        upgrade="apt update"
        updateReleaseInfoChange='apt-get --allow-releaseinfo-change update'

    elif { [[ -f "/etc/issue" ]] && grep -qi "ubuntu" /etc/issue; } || { [[ -f "/proc/version" ]] && grep -qi "ubuntu" /proc/version; }; then
        release="ubuntu"
        installType='apt -y install'
        upgrade="apt update"
        updateReleaseInfoChange='apt-get --allow-releaseinfo-change update'
        if grep </etc/issue -q -i "16."; then
            release=
        fi
    fi

    if [[ -z ${release} ]]; then
        echoContent red "\n本脚本不支持此系统，请将下方日志反馈给开发者\n"
        echoContent yellow "$(cat /etc/issue)"
        echoContent yellow "$(cat /proc/version)"
        return 1
    fi
}

checkCPUVendor() {
    case $(uname -m) in
    amd64|x86_64) xrayCoreCPUVendor=Xray-linux-64 ;;
    armv8|aarch64) xrayCoreCPUVendor=Xray-linux-arm64-v8a ;;
    *) echoContent red " ---> 不支持此 CPU 架构"; return 1 ;;
    esac
}

# 初始化全局变量
initVar() {
    echoType='echo -e'
    xrayCoreCPUVendor=""
    domain=
    coreInstallType=
    currentInstallProtocolType=
    selectCustomInstallType=
    configPath=
    xrayVLESSXHTTPTLSPort=
    xHTTPTLSPort=
    currentPath=
    currentHost=
    customPath=
    currentUUID=
    cronName=$1
    sslRenewalThresholdDays=7
    lastInstallationConfig=
    subMd5=
    xhttpH3Up=50
    inboundConfig=/etc/v2ray-agent/xray/conf/08_VLESS_XHTTP_inbounds.json
    remoteList=/etc/v2ray-agent/subscribe_remote/remoteSubscribeUrl
}

confirm() {
    local reply
    read -r -p "$1 [y/N]:" reply && [[ "${reply}" == [yY] ]]
}

usePrevious() {
    [[ -n "$2" ]] && { [[ -n "${lastInstallationConfig}" ]] || confirm "是否沿用上次的$1？"; }
}

isNumber() {
    [[ "${1:-}" =~ ^[0-9]+$ ]]
}

buildXrayXHTTPConfig() {
    local port=$1 domainName=$2 customPath=$3 uuidValue=$4 installTypes=$5 brutalUp=$6
    jq -n --arg domain "${domainName}" --arg path "/${customPath#\/}xHTTP" \
        --arg brutalUp "${brutalUp}" --arg installTypes "${installTypes}" \
        --arg id "${uuidValue}" --argjson publicPort "${port}" '
      def inbound($tag; $alpn; $h3):
        {listen:"::",port:$publicPort,protocol:"vless",tag:$tag,
         settings:{clients:[{id:$id}],decryption:"none"},
         streamSettings:({network:"xhttp",security:"tls",
           tlsSettings:({serverName:$domain,minVersion:"1.2",rejectUnknownSni:true,
             certificates:[{certificateFile:("/etc/v2ray-agent/tls/"+$domain+".crt"),keyFile:("/etc/v2ray-agent/tls/"+$domain+".key")}]}
             + (if $alpn == "h3" then {alpn:["h3"]} else {} end)),
           xhttpSettings:{host:$domain,path:$path,mode:"auto"}}
           + (if $h3 then {finalmask:{quicParams:({maxIncomingStreams:4096} + (if $brutalUp == "0" then {} else {congestion:"force-brutal",brutalUp:($brutalUp + " mbps")} end))}} else {} end))};
      {inbounds:[
        (if ($installTypes | contains(",2,")) then inbound("VLESSXHTTPTLS"; "h2"; false) else empty end),
        (if ($installTypes | contains(",1,")) then inbound("VLESSXHTTPH3"; "h3"; true) else empty end)
      ]}'
}

buildVLESSXHTTPTLSURI() {
    local address=$1 port=$2 uuidValue=$3 domainName=$4 pathValue=$5 modeValue=$6 name=$7 alpn=${8:-h2}
    printf 'vless://%s@%s:%s?encryption=none&security=tls&type=xhttp&sni=%s&host=%s&fp=chrome&alpn=%s&path=%%2F%s&mode=%s#%s\n' \
        "${uuidValue}" "${address}" "${port}" "${domainName}" "${domainName}" "${alpn}" "${pathValue#\/}" "${modeValue}" "${name}"
}

buildMihomoXHTTPTLSNode() {
    local address=$1 port=$2 uuidValue=$3 domainName=$4 pathValue=$5 modeValue=$6 name=$7 alpn=${8:-h2}
    pathValue="/${pathValue#\/}"
    cat <<EOF
  - name: "${name}"
    type: vless
    server: ${address}
    port: ${port}
    uuid: ${uuidValue}
    udp: true
    tls: true
    network: xhttp
    packet-encoding: xudp
    client-fingerprint: chrome
    alpn: [${alpn}]
    servername: ${domainName}
    xhttp-opts:
      path: ${pathValue}
      host: ${domainName}
      mode: ${modeValue}
EOF
}

# 检测安装方式
readInstallType() {
    coreInstallType=
    configPath=
    if [[ -f /etc/v2ray-agent/xray/xray && -f "${inboundConfig}" ]]; then
        configPath=/etc/v2ray-agent/xray/conf/
        coreInstallType=1
    fi
}

# 只操作正在使用的防火墙；未启用时无需写规则。
allowPort() {
    local port=$1 type=${2:-tcp} rule="$1/${2:-tcp}"
    if command -v ufw >/dev/null && LC_ALL=C ufw status | grep -q '^Status: active'; then
        ufw allow "${rule}" || return 1
    elif command -v firewall-cmd >/dev/null && firewall-cmd --state >/dev/null 2>&1; then
        firewall-cmd --zone=public --permanent --query-port="${rule}" >/dev/null ||
            firewall-cmd --zone=public --permanent --add-port="${rule}" || return 1
        firewall-cmd --zone=public --query-port="${rule}" >/dev/null ||
            firewall-cmd --zone=public --add-port="${rule}" || return 1
    elif command -v netfilter-persistent >/dev/null && systemctl is-active --quiet netfilter-persistent; then
        local args=(-p "${type}" --dport "${port}" -m comment --comment "allow ${rule}(mack-a)" -j ACCEPT)
        if ! iptables -C INPUT "${args[@]}" 2>/dev/null; then
            iptables -I INPUT "${args[@]}" && netfilter-persistent save || return 1
        fi
    fi
}

# 仅 H3 直连地址缺失时查询；优先 IPv4。
getPublicIP() {
    local family ip
    for family in 4 6; do
        ip=$(curl -fsS "-${family}" --max-time 8 https://www.cloudflare.com/cdn-cgi/trace | sed -n 's/^ip=//p')
        if [[ -n "${ip}" ]]; then
            printf '%s\n' "${ip}"
            return 0
        fi
    done
    return 1
}

# 读取上次安装的配置
readLastInstallationConfig() {
    if [[ -n "${configPath}" ]] && confirm "是否沿用上次的安装配置？"; then
        lastInstallationConfig=true
    fi
}

# 仅在启动和重写入站配置后读取，菜单与订阅使用同一份值。
readXrayConfig() {
    local fields digest
    fields=$(jq -er '
        def h3: .streamSettings.tlsSettings.alpn[0] == "h3";
        .inbounds as $all | $all[0] |
        [.settings.clients[0].id, (.streamSettings.tlsSettings.serverName // .streamSettings.xhttpSettings.host),
         .port, .streamSettings.xhttpSettings.path,
         ($all | map(if h3 then "1" else "2" end) | join(",")),
         ([$all[] | select(h3) | .streamSettings.finalmask.quicParams.brutalUp][0] // "0")] |
        select(all(.[]; . != null and . != "")) | @tsv' "${inboundConfig}") || return 1
    IFS=$'\t' read -r currentUUID currentHost xrayVLESSXHTTPTLSPort currentPath currentInstallProtocolType xhttpH3Up <<<"${fields}"
    currentPath=${currentPath#/}
    currentPath=${currentPath%xHTTP}
    currentInstallProtocolType=",${currentInstallProtocolType},"
    xhttpH3Up=${xhttpH3Up% mbps}
    digest=$(printf '%s\n' "${currentUUID}" | md5sum) || return 1
    subMd5=${digest%% *}
}

xrayRunning() {
    if [[ ${release} == alpine ]]; then
        rc-service xray status >/dev/null 2>&1
    else
        systemctl is-active --quiet xray.service
    fi
}

# 状态展示
showInstallStatus() {
    if [[ -n "${coreInstallType}" ]]; then
        if xrayRunning; then
            echoContent yellow "\n核心: Xray-core[运行中]"
        else
            echoContent yellow "\n核心: Xray-core[未运行]"
        fi

        if [[ -n ${currentInstallProtocolType} ]]; then
            echoContent yellow "已安装协议: \c"
        fi
        if [[ ${currentInstallProtocolType} == *,2,* ]]; then
            echoContent yellow "VLESS+XHTTP+TLS \c"
        fi
        if [[ ${currentInstallProtocolType} == *,1,* ]]; then
            echoContent yellow "VLESS+XHTTP+H3 \c"
        fi
    fi
}

# Remove a core service without assuming that it matches coreInstallType.
removeCoreService() {
    local core=$1 unit="${1}.service" initScript="/etc/init.d/${1}" loadState

    if [[ "${release}" == "alpine" ]]; then
        if [[ -f "${initScript}" ]]; then
            # Inactive services are already stopped; do not hide a real stop failure.
            if rc-service "${core}" status >/dev/null 2>&1; then
                rc-service "${core}" stop || return 1
            fi
        fi
        if [[ -e "/etc/runlevels/default/${core}" || -L "/etc/runlevels/default/${core}" ]]; then
            rc-update del "${core}" default || return 1
        fi
        rm -f "${initScript}" || return 1
    else
        if command -v systemctl >/dev/null 2>&1; then
            loadState=$(systemctl show -p LoadState --value "${unit}") || return 1
            if [[ -e "/etc/systemd/system/${unit}" || -L "/etc/systemd/system/${unit}" ||
                (-n "${loadState}" && "${loadState}" != not-found) ]]; then
                systemctl stop "${unit}" || return 1
                systemctl disable "${unit}" || return 1
                if systemctl is-active --quiet "${unit}"; then
                    echoContent red " ---> ${unit}: service is still active"
                    return 1
                fi
                # Package-owned units under /lib or /usr/lib are only disabled.
                rm -f "/etc/systemd/system/${unit}" || return 1
                systemctl daemon-reload || return 1
            fi
        elif [[ -e "/etc/systemd/system/${unit}" || -L "/etc/systemd/system/${unit}" ]]; then
            echoContent red " ---> ${unit}: systemctl is unavailable"
            return 1
        fi
    fi
    # A missing unit must not let cleanup delete files used by an orphan process.
    local pattern='^/etc/v2ray-agent/xray/xray([[:space:]]|$)'
    if [[ ${core} == xhttp-subscribe ]]; then
        pattern='(^|/)openssl s_server .* -cert /etc/v2ray-agent/tls/.* -WWW([[:space:]]|$)'
    fi
    if pgrep -f "${pattern}" >/dev/null 2>&1; then
        echoContent red " ---> ${core} 仍在运行，已停止清理"
        return 1
    fi
    return 0
}

initVar "$1"
checkSystem || exit 1
checkCPUVendor || exit 1

readInstallType
if [[ -n "${configPath}" ]] && ! readXrayConfig; then
    echoContent red " ---> 无法读取 Xray 入站配置，请检查配置和 jq"
    configPath=
    coreInstallType=
fi

# -------------------------------------------------------------

# 初始化安装目录
mkdirTools() {
    mkdir -p /etc/v2ray-agent/tls
}
# 安装工具包
installTools() {
    echoContent skyBlue "\n安装工具"
    local tool package
    if [[ ${release} == ubuntu ]]; then
        dpkg --configure -a || return 1
    fi
    if [[ ${release} == centos ]]; then
        ${installType} epel-release || return 1
    elif ! ${upgrade} >/etc/v2ray-agent/install.log 2>&1; then
        if [[ -n ${updateReleaseInfoChange} ]] && grep -q changed /etc/v2ray-agent/install.log; then
            ${updateReleaseInfoChange} || return 1
        else
            echoContent red " ---> 更新软件源失败，请检查 /etc/v2ray-agent/install.log"
            return 1
        fi
    fi
    for tool in wget curl unzip socat tar crontab jq openssl cmp; do
        command -v "${tool}" >/dev/null && continue
        package=${tool}
        case ${tool} in
        crontab)
            package=cron
            [[ ${release} == centos ]] && package=cronie
            [[ ${release} == alpine ]] && package=busybox
            ;;
        cmp) package=diffutils ;;
        esac
        echoContent green " ---> 安装 ${package}"
        ${installType} "${package}" && command -v "${tool}" >/dev/null || return 1
    done
    if [[ ! -x "$HOME/.acme.sh/acme.sh" ]]; then
        echoContent green " ---> 安装 acme.sh"
        # get.acme.sh 给首个参数添加 -- 前缀；续期由本脚本的 RenewTLS 负责。
        if ! curl -fsSL https://get.acme.sh | sh -s -- nocron >/etc/v2ray-agent/tls/acme.log 2>&1 || [[ ! -x "$HOME/.acme.sh/acme.sh" ]]; then
            echoContent red " ---> acme.sh 安装失败，请检查 /etc/v2ray-agent/tls/acme.log"
            return 1
        fi
    fi
}
# 开机启动
bootStartup() {
    local serviceName=$1
    if [[ "${release}" == "alpine" ]]; then
        rc-update add "${serviceName}" default
    else
        systemctl daemon-reload || return 1
        systemctl enable "${serviceName}"
    fi
}

# 订阅服务定义文件路径
subscribeServiceFile() {
    if [[ "${release}" == "alpine" ]]; then
        printf '%s\n' /etc/init.d/xhttp-subscribe
    else
        printf '%s\n' /etc/systemd/system/xhttp-subscribe.service
    fi
}

# 订阅端口以服务定义里的 -accept 为唯一持久化来源，缺失时回退默认 8443
readSubscribePort() {
    local serviceFile port
    serviceFile=$(subscribeServiceFile)
    port=
    if [[ -f "${serviceFile}" ]]; then
        port=$(sed -n 's/.*-accept[[:space:]]\([0-9][0-9]*\).*/\1/p' "${serviceFile}" | head -n 1)
    fi
    if [[ ${port} =~ ^[0-9]{1,5}$ ]] && (( 10#${port} > 0 && 10#${port} <= 65535 )); then
        printf '%s\n' "$((10#${port}))"
    else
        printf '%s\n' 8443
    fi
}

subscriptionServiceDefinition() {
    local opensslPath subscribePort=$1
    opensslPath=$(command -v openssl) || return 1
    if [[ "${release}" == "alpine" ]]; then
        cat <<EOF
#!/sbin/openrc-run

description="Mihomo YAML HTTPS subscription"
command="${opensslPath}"
command_args="s_server -accept ${subscribePort} -cert /etc/v2ray-agent/tls/${currentHost}.crt -key /etc/v2ray-agent/tls/${currentHost}.key -WWW -quiet"
command_background=true
directory="/etc/v2ray-agent/subscribe/http"
pidfile="/run/xhttp-subscribe.pid"
EOF
    else
        cat <<EOF
[Unit]
Description=Mihomo YAML HTTPS subscription
After=network.target

[Service]
Type=simple
WorkingDirectory=/etc/v2ray-agent/subscribe/http
ExecStart=${opensslPath} s_server -accept ${subscribePort} -cert /etc/v2ray-agent/tls/${currentHost}.crt -key /etc/v2ray-agent/tls/${currentHost}.key -WWW -quiet
Restart=on-failure
RestartSec=2
NoNewPrivileges=true
ProtectSystem=strict
ProtectHome=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
    fi
}

installSubscriptionHTTPService() {
    local serviceFile definition
    serviceFile=$(subscribeServiceFile)
    definition=$(subscriptionServiceDefinition "$1") || return 1
    if [[ -f "${serviceFile}" && $(<"${serviceFile}") == "${definition}" ]]; then
        if [[ "${release}" == alpine ]]; then
            [[ -x "${serviceFile}" && -L /etc/runlevels/default/xhttp-subscribe ]] && return 0
        elif systemctl is-enabled --quiet xhttp-subscribe.service; then
            return 0
        fi
    fi
    allowPort "$1" || return 1
    printf '%s\n' "${definition}" >"${serviceFile}" || return 1
    if [[ "${release}" == alpine ]]; then
        chmod 755 "${serviceFile}" || return 1
    fi
    bootStartup "${serviceFile##*/}"
}

handleSubscriptionHTTPS() {
    local action=$1
    if [[ "${release}" == "alpine" ]]; then
        if [[ "${action}" == restart ]] && ! rc-service xhttp-subscribe status >/dev/null 2>&1; then
            action=start
        fi
        rc-service xhttp-subscribe "${action}"
    else
        systemctl "${action}" xhttp-subscribe.service
    fi
}

# 目录换入后必须重启，让 OpenSSL 从新工作目录读取文件。
activateSubscription() {
    local port=$1 path="s/clashMeta/${subMd5}"
    installSubscriptionHTTPService "${port}" || {
        echoContent red " ---> HTTPS 订阅服务安装失败"
        return 1
    }
    if ! handleSubscriptionHTTPS restart || ! curl -kfs --noproxy '*' --retry 2 --retry-connrefused --max-time 3 \
        "https://127.0.0.1:${port}/${path}" | cmp -s - "/etc/v2ray-agent/subscribe/http/${path}"; then
        echoContent red " ---> HTTPS 订阅服务启动或文件校验失败，请检查 ${port} 端口和服务日志"
        return 1
    fi
}

# 初始化TLS证书域名
initTLSDomain() {
    echoContent skyBlue "\n配置 TLS 证书域名"
    if usePrevious '域名' "${currentHost}"; then
        domain=${currentHost}
    else
        while :; do
            read -r -p '请输入证书域名（例如 www.example.com）:' domain || return 1
            [[ ${domain} =~ ^[[:alnum:]-]+(\.[[:alnum:]-]+)+$ ]] && break
            echoContent red " ---> 域名格式错误，请重新输入"
        done
    fi
    echoContent yellow " ---> 域名: ${domain}"
}

# ACME 账户邮箱由 acme.sh 自行保存，不直接编辑账户配置。
customSSLEmail() {
    while :; do
        read -r -p '请输入 ACME 账户邮箱:' sslEmail || return 1
        [[ ${sslEmail} == ?*@?* ]] && return 0
        echoContent red " ---> 邮箱格式错误，请重新输入"
    done
}
# DNS API申请证书
switchDNSAPI() {
    local choice parent=${domain#*.}
    if ! confirm '是否使用 DNS API 申请证书（支持 NAT）？'; then
        echoContent yellow ' ---> 独立验证需要开放 80/tcp'
        allowPort 80
        return $?
    fi
    echoContent yellow '1.Cloudflare（默认）\n2.Aliyun'
    read -r -p '请选择 [回车默认 1]:' choice || return 1
    case ${choice:-1} in
    1) dnsAPIType=dns_cf ;;
    2) dnsAPIType=dns_ali ;;
    *) echoContent red ' ---> 选择无效'; return 1 ;;
    esac
    while :; do
        if [[ ${dnsAPIType} == dns_cf ]]; then
            read -rs -p '请输入 Cloudflare API Token:' CF_Token || return 1
            echo
            [[ -n ${CF_Token} ]] && break
        else
            read -rs -p '请输入 Ali Key:' Ali_Key || return 1
            echo
            read -rs -p '请输入 Ali Secret:' Ali_Secret || return 1
            echo
            [[ -n ${Ali_Key} && -n ${Ali_Secret} ]] && break
        fi
        echoContent red ' ---> 输入为空，请重新输入'
    done
    if [[ ${parent} == *.* ]] && confirm "是否申请 *.${parent} 通配符证书？"; then
        acmeDomain="*.${parent}"
    fi
}
# 选择ssl安装类型
switchSSLType() {
    local choice
    echoContent yellow "1.Let's Encrypt（默认）\n2.ZeroSSL\n3.Buypass（不支持 DNS 申请）"
    read -r -p "请选择 [回车默认 1]:" choice || return 1
    case ${choice:-1} in
    1) sslType=letsencrypt ;;
    2) sslType=zerossl ;;
    3) sslType=buypass ;;
    *) echoContent red ' ---> 选择无效'; return 1 ;;
    esac
    if [[ -n ${dnsAPIType} && ${sslType} == buypass ]]; then
        echoContent red " ---> Buypass 不支持 DNS API 申请证书"
        return 1
    fi
    printf '%s\n' "${sslType}" >/etc/v2ray-agent/tls/ssl_type
}

# 安装SSL证书
acmeInstallSSL() {
    local -a sslOptions=(-d "${acmeDomain}" -k ec-256 --server "${sslType}")
    [[ -z ${sslEmail} ]] || sslOptions+=(--accountemail "${sslEmail}")
    if [[ -n ${dnsAPIType} ]]; then
        sslOptions+=(--dns "${dnsAPIType}")
        [[ ${acmeDomain} == "${domain}" ]] || sslOptions+=(-d "${domain#*.}")
    else
        sslOptions+=(--standalone)
    fi
    echoContent green " ---> 正在申请 ${acmeDomain} 证书"
    CF_Token="${CF_Token}" Ali_Key="${Ali_Key}" Ali_Secret="${Ali_Secret}" \
        "$HOME/.acme.sh/acme.sh" --issue "${sslOptions[@]}" >>/etc/v2ray-agent/tls/acme.log 2>&1
}
# 检测端口是否占用
checkPort() {
    local portHex protocol
    local -a protocols=() tables
    if [[ ! $1 =~ ^[0-9]{1,5}$ ]] || (( 10#$1 < 1 || 10#$1 > 65535 )); then
        echoContent red ' ---> 端口范围应为 1-65535'
        return 1
    fi
    [[ ${2:-,2,} == *,2,* ]] && protocols+=(tcp)
    [[ ${2:-} == *,1,* ]] && protocols+=(udp)
    printf -v portHex '%04X' "$((10#$1))"
    for protocol in "${protocols[@]}"; do
        tables=("/proc/net/${protocol}")
        [[ ! -e /proc/net/${protocol}6 ]] || tables+=("/proc/net/${protocol}6")
        # TCP 仅查 LISTEN，UDP 检查所有已绑定的本地端口。
        if ! awk -v port="${portHex}" -v proto="${protocol}" '
            (proto == "udp" || $4 == "0A") && substr($2, index($2, ":") + 1) == port { exit 1 }
        ' "${tables[@]}"; then
            echoContent red " ---> $1/${protocol} 端口被占用或无法检测"
            return 1
        fi
    done
}

# 只接受目标主机或字面量 *.父域的完整证书对，不能用后缀通配其他主机。
acmeDomainFor() {
    local name prefix
    for name in "$1" "*.${1#*.}"; do
        prefix="$HOME/.acme.sh/${name}_ecc/${name}"
        if [[ -s ${prefix}.cer && -s ${prefix}.key ]]; then
            printf '%s\n' "${name}"
            return 0
        fi
    done
    return 1
}

deployTLS() {
    local base="/etc/v2ray-agent/tls/$1"
    if ! "$HOME/.acme.sh/acme.sh" --install-cert -d "$2" --ecc \
        --fullchain-file "${base}.crt" --key-file "${base}.key" >/dev/null ||
        [[ ! -s ${base}.crt || ! -s ${base}.key ]]; then
        echoContent red " ---> $1 证书部署失败"
        return 1
    fi
}

installTLS() {
    local base="/etc/v2ray-agent/tls/${domain}" acmeDomain
    local dnsAPIType= CF_Token= Ali_Key= Ali_Secret= sslType= sslEmail= attempt
    echoContent skyBlue "\n配置 TLS 证书"
    if acmeDomain=$(acmeDomainFor "${domain}"); then
        if [[ -s ${base}.crt && -s ${base}.key && -z ${lastInstallationConfig} ]] &&
            confirm "是否重新部署 ${domain} 的 ACME 证书？"; then
            deployTLS "${domain}" "${acmeDomain}" || return 1
        fi
        renewalTLS "${domain}"
        return $?
    fi
    if [[ -s ${base}.crt && -s ${base}.key ]]; then
        echoContent green ' ---> 使用已有自定义证书'
        return 0
    fi
    if [[ ! -x $HOME/.acme.sh/acme.sh ]]; then
        echoContent red ' ---> 未安装 acme.sh'
        return 1
    fi
    acmeDomain=${domain}
    switchDNSAPI || return 1
    switchSSLType || return 1
    if [[ ${sslType} != letsencrypt ]] && ! grep -q '^ACCOUNT_EMAIL=' "$HOME/.acme.sh/account.conf" 2>/dev/null; then
        customSSLEmail || return 1
    fi
    for attempt in 1 2; do
        if acmeInstallSSL; then
            deployTLS "${domain}" "${acmeDomain}" || return 1
            echoContent green ' ---> TLS 生成成功'
            return 0
        fi
        echoContent red ' ---> 签发失败，请检查 /etc/v2ray-agent/tls/acme.log'
        [[ ${attempt} == 1 ]] || return 1
        if tail -n 10 /etc/v2ray-agent/tls/acme.log | grep -q 'Could not validate email address as valid'; then
            confirm '是否重新输入邮箱地址？' && customSSLEmail || return 1
        else
            confirm '是否重新申请证书？' || return 1
            dnsAPIType=; acmeDomain=${domain}
            switchDNSAPI || return 1
        fi
    done
}

# 初始化随机字符串
initRandomPath() {
    local chars="abcdefghijklmnopqrtuxyz"
    local i
    customPath=
    for i in {1..4}; do
        customPath+="${chars:RANDOM%${#chars}:1}"
    done
}

# 自定义/随机路径
randomPathFunction() {
    echoContent skyBlue "\n配置 XHTTP 路径"
    if usePrevious '路径' "${currentPath}"; then
        customPath=${currentPath}
    else
        read -r -p '请输入路径（无需斜杠，回车随机）:' customPath || return 1
        [[ -n "${customPath}" ]] || initRandomPath
        currentPath=${customPath}
    fi
    echoContent yellow " ---> 路径: ${currentPath}"
}

# 只管理脚本写入的整行，不改用户自己安排的续期或其他 ACME 任务。
updateCronTLS() (
    local job='30 1 * * * /bin/bash /etc/v2ray-agent/install.sh RenewTLS >> /etc/v2ray-agent/crontab_tls.log 2>&1'
    local tmp err
    tmp=$(mktemp -d) || return 1
    trap 'rm -rf "${tmp}"' EXIT
    if ! err=$(LC_ALL=C crontab -l 2>&1 >"${tmp}/old"); then
        # Debian/Cronie 与 BusyBox 在首次写入前均可能返回非零。
        case ${err} in
        'no crontab for root'|"crontab: can't open 'root': No such file or directory") : >"${tmp}/old" || return 1 ;;
        *) echoContent red " ---> 读取定时任务失败: ${err}"; return 1 ;;
        esac
    fi
    awk -v job="${job}" '$0 != job' "${tmp}/old" >"${tmp}/new" || return 1
    if [[ $1 == install ]]; then
        printf '%s\n' "${job}" >>"${tmp}/new" || return 1
    fi
    cmp -s "${tmp}/old" "${tmp}/new" && return 0
    # BusyBox 的部分写入错误只报到 stderr，需读回确认。
    if ! crontab "${tmp}/new" || ! crontab -l >"${tmp}/actual" || ! cmp -s "${tmp}/new" "${tmp}/actual"; then
        echoContent red ' ---> 更新证书定时任务失败'
        return 1
    fi
)

installCronTLS() {
    updateCronTLS install || return 1
    echoContent green ' ---> 已设置证书定时任务'
}

removeCronTLS() {
    command -v crontab >/dev/null 2>&1 || return 0
    updateCronTLS remove
}
certificateDateEpoch() {
    if [[ "${release}" == "alpine" ]]; then
        TZ=UTC LC_ALL=C date -D '%b %e %T %Y' -d "${1% GMT}" +%s
    else
        date +%s -d "$1"
    fi
}
# 更新证书
renewalTLS() {
    local domain=${1:-${currentHost}} acmeDomain
    local base="/etc/v2ray-agent/tls/${domain}"
    echoContent skyBlue "\n检查 TLS 证书: ${domain}"
    if [[ -z ${domain} ]] || ! acmeDomain=$(acmeDomainFor "${domain}"); then
        if [[ -n ${domain} && -s ${base}.crt && -s ${base}.key ]]; then
            echoContent yellow ' ---> 自定义证书不由脚本续期'
            return 0
        fi
        echoContent red ' ---> 未安装证书'
        return 1
    fi
    local acmeCertPath="$HOME/.acme.sh/${acmeDomain}_ecc/${acmeDomain}.cer"
    local certPath="${base}.crt" deploy=false
    if [[ ! -s ${certPath} || ! -s ${base}.key ]]; then
        certPath=${acmeCertPath}
        deploy=true
    fi

    local notAfter
    if ! notAfter=$(openssl x509 -in "${certPath}" -noout -enddate 2>/dev/null); then
        echoContent red " ---> 无法读取证书真实到期时间"
        return 1
    fi
    notAfter=${notAfter#notAfter=}
    if [[ -z "${notAfter}" ]]; then
        echoContent red " ---> 无法解析证书真实到期时间"
        return 1
    fi

    local expiryTime
    if ! expiryTime=$(certificateDateEpoch "${notAfter}" 2>/dev/null); then
        echoContent red " ---> 无法解析证书真实到期时间"
        return 1
    fi
    local currentTime
    currentTime=$(date +%s) || return 1
    local remainingSeconds=$((expiryTime - currentTime))
    local remainingDays
    local tlsStatus
    if ((remainingSeconds <= 0)); then
        remainingDays=0
        tlsStatus="已过期"
    else
        remainingDays=$(((remainingSeconds + 86399) / 86400))
        tlsStatus=${remainingDays}
    fi

    echoContent skyBlue " ---> 证书检查日期:$(date "+%F %H:%M:%S")"
    echoContent skyBlue " ---> 证书真实到期时间:${notAfter}"
    echoContent skyBlue " ---> 证书剩余天数:${tlsStatus}"

    if ((remainingSeconds > sslRenewalThresholdDays * 86400)) && [[ ${deploy} == false ]]; then
        echoContent green " ---> 证书有效"
        return 0
    fi

    local stopped=false status=0 newNotAfter newExpiry
    # ACME 可能已通过其他任务完成续期，优先部署现有的新证书。
    if ! openssl x509 -in "${acmeCertPath}" -noout -checkend "$((sslRenewalThresholdDays * 86400))" >/dev/null; then
        echoContent yellow " ---> 证书进入 ${sslRenewalThresholdDays} 天续期窗口，开始更新"
        if [[ ${coreInstallType} == 1 && ${xrayVLESSXHTTPTLSPort} == 80 ]]; then
            handleXray stop || return 1
            stopped=true
        fi
        "$HOME/.acme.sh/acme.sh" --renew -d "${acmeDomain}" --ecc || status=1
    fi
    if ((status == 0)) && deployTLS "${domain}" "${acmeDomain}" &&
        newNotAfter=$(openssl x509 -in "${base}.crt" -noout -enddate) &&
        newExpiry=$(certificateDateEpoch "${newNotAfter#notAfter=}") &&
        ((newExpiry > currentTime && (newExpiry > expiryTime || remainingSeconds > sslRenewalThresholdDays * 86400))); then
        echoContent green " ---> 证书已部署，到期时间: ${newNotAfter#notAfter=}"
    else
        echoContent red ' ---> 证书续期或部署失败'
        [[ ${stopped} == false ]] || handleXray start
        return 1
    fi

    # 安装时由后续安装流程启动新配置；不要重载旧域名对应的服务。
    if [[ ${stopped} == true ]]; then
        handleXray start || status=1
    elif [[ -z ${1:-} && ${coreInstallType} == 1 ]]; then
        reloadCore || status=1
    fi
    if [[ -z ${1:-} && -e $(subscribeServiceFile) ]]; then
        handleSubscriptionHTTPS restart || {
            echoContent red ' ---> HTTPS 订阅服务重启失败'
            status=1
        }
    fi
    return "${status}"
}

# Download and validate the new binary before replacing the installed core.
installCoreRelease() (
    local version=$1 coreDir=/etc/v2ray-agent/xray binary tmpDir
    local -a wgetArgs=(-q)
    [[ "${version}" =~ ^v[0-9][A-Za-z0-9._-]*$ ]] || {
        echoContent red " ---> 无法读取有效的核心版本，保留当前程序"
        return 1
    }
    mkdir -p "${coreDir}" || return 1
    tmpDir=$(mktemp -d "${coreDir}/.release.XXXXXX") || return 1
    trap 'rm -rf "${tmpDir}"' EXIT
    if [[ "${release}" != alpine ]] && wget --help | grep -q show-progress; then
        wgetArgs+=(--show-progress)
    fi
    wget "${wgetArgs[@]}" -O "${tmpDir}/archive.zip" \
        "https://github.com/XTLS/Xray-core/releases/download/${version}/${xrayCoreCPUVendor}.zip" &&
        unzip -oq "${tmpDir}/archive.zip" -d "${tmpDir}" || return 1
    binary="${tmpDir}/xray"
    [[ -s "${binary}" ]] && chmod 755 "${binary}" && "${binary}" --version >/dev/null 2>&1 || return 1
    # 核心管理沿用现有配置；新装和重装则在安装核心后才写入配置。
    if [[ ${2:-} == check ]]; then
        "${binary}" run -test -confdir "${coreDir}/conf" || return 1
    fi
    mv -f "${binary}" "${coreDir}/xray"
)

# 每次操作只查询一次，回退时显示和选择共用同一份列表。
xrayVersions() (
    set -o pipefail
    local api=https://api.github.com/repos/XTLS/Xray-core/releases
    case $1 in
    stable) curl -fsSL "${api}/latest" | jq -er '.tag_name // empty' ;;
    preview) curl -fsSL "${api}?per_page=5" | jq -er 'map(select(.prerelease and (.draft | not)))[0].tag_name // empty' ;;
    rollback) curl -fsSL "${api}?per_page=50" | jq -er 'map(select(.prerelease == false and .draft == false))[:5][].tag_name' ;;
    esac
)

currentXrayVersion() {
    /etc/v2ray-agent/xray/xray --version | awk 'NR == 1 && NF >= 2 {print "v" $2}'
}

installXray() {
    local version
    echoContent skyBlue "\n安装 Xray-core"
    if [[ -f /etc/v2ray-agent/xray/xray ]]; then
        [[ -z "${lastInstallationConfig}" ]] || return 0
        echoContent green " ---> 当前版本：$(currentXrayVersion)"
        confirm "是否更新到最新稳定版？" || return 0
    fi
    version=$(xrayVersions stable) || {
        echoContent red " ---> 无法获取 Xray-core 稳定版"
        return 1
    }
    echoContent green " ---> Xray-core 版本：${version}"
    installCoreRelease "${version}"
}

# xray版本管理
xrayVersionManageMenu() {
    local selectXrayType
    echoContent skyBlue "\nXray 版本管理"
    if [[ "${coreInstallType}" != "1" ]]; then
        echoContent red " ---> 没有检测到安装目录，请执行脚本安装内容"
        return 1
    fi
    echoContent red "\n=============================================================="
    echoContent yellow "1.升级Xray-core"
    echoContent yellow "2.升级Xray-core 预览版"
    echoContent yellow "3.回退Xray-core"
    echoContent yellow "4.关闭Xray-core"
    echoContent yellow "5.打开Xray-core"
    echoContent yellow "6.重启Xray-core"
    echoContent yellow "7.查看日志"
    echoContent red "=============================================================="
    read -r -p "请选择 [回车取消]:" selectXrayType || return 1
    case "${selectXrayType}" in
    1) updateXray stable ;;
    2) updateXray preview ;;
    3) updateXray rollback ;;
    4) handleXray stop ;;
    5) handleXray start ;;
    6) reloadCore ;;
    7) checkLog ;;
    '') return 0 ;;
    *) echoContent red " ---> 选择无效"; return 1 ;;
    esac
}

# 更新Xray
updateXray() {
    local current version action=更新 choice i
    local -a versions
    current=$(currentXrayVersion)
    echoContent green " ---> 当前版本：${current}"
    version=$(xrayVersions "$1") || {
        echoContent red " ---> 未获取到可用的 Xray-core 版本"
        return 1
    }
    if [[ $1 == rollback ]]; then
        echoContent yellow "仅列出最近五个稳定版，旧版可能不兼容当前配置。"
        mapfile -t versions <<<"${version}"
        for i in "${!versions[@]}"; do
            echoContent skyBlue "$((i + 1)).${versions[i]}"
        done
        read -r -p "请选择要回退的版本编号 [回车取消]:" choice || return 1
        [[ -n "${choice}" ]] || return 0
        if [[ ! ${choice} =~ ^[1-5]$ ]] || (( choice > ${#versions[@]} )); then
            echoContent red " ---> 输入有误"
            return 1
        fi
        version=${versions[choice - 1]}
        action=回退
    elif [[ "${version}" == "${current}" ]]; then
        action=重新安装
    fi
    confirm "是否${action} Xray-core ${version}？" || return 0
    installCoreRelease "${version}" check || return 1
    reloadCore
}

# Xray开机自启
installXrayService() {
    echoContent skyBlue "\n配置 Xray 开机自启"
    if [[ "${release}" != alpine ]]; then
        cat <<EOF >/etc/systemd/system/xray.service || return 1
[Unit]
Description=Xray Service
Documentation=https://github.com/xtls
After=network.target nss-lookup.target
[Service]
User=root
ExecStart=/etc/v2ray-agent/xray/xray run -confdir /etc/v2ray-agent/xray/conf
Restart=on-failure
RestartPreventExitStatus=23
LimitNPROC=infinity
LimitNOFILE=infinity
[Install]
WantedBy=multi-user.target
EOF
        bootStartup xray.service || return 1
    else
        cat <<EOF >/etc/init.d/xray || return 1
#!/sbin/openrc-run

description="xray service"
command="/etc/v2ray-agent/xray/xray"
command_args="run -confdir /etc/v2ray-agent/xray/conf"
command_background=true
pidfile="/var/run/xray.pid"
EOF
        chmod +x /etc/init.d/xray || return 1
        bootStartup xray || return 1
    fi
    echoContent green " ---> 配置 Xray 开机自启成功"
}

# 操作xray
handleXray() {
    local action=$1 label=启动 serviceFile=/etc/systemd/system/xray.service
    local -a service=(systemctl "${action}" xray.service)
    if [[ "${release}" == alpine ]]; then
        serviceFile=/etc/init.d/xray
        service=(rc-service xray "${action}")
    fi
    if [[ ${action} == stop ]]; then
        label=关闭
        [[ -f "${serviceFile}" ]] || return 0
    fi
    if ! "${service[@]}" || { [[ ${action} == start ]] && ! xrayRunning; }; then
        echoContent red " ---> Xray ${label}失败，请检查服务日志"
        return 1
    fi
    echoContent green " ---> Xray ${label}成功"
}

addXrayOutbound() {
    local tag=$1
    cat <<EOF >"/etc/v2ray-agent/xray/conf/${tag}.json"
{
    "outbounds":[
        {
            "protocol":"freedom",
            "settings": {
                "domainStrategy":"UseIP"
            },
            "tag":"${tag}"
        }
    ]
}
EOF
}

# 初始化Xray 配置文件
initXrayConfig() {
    coreInstallType=1
    configPath=/etc/v2ray-agent/xray/conf/
    mkdir -p "${configPath}" || return 1
    echoContent skyBlue "\n初始化 Xray 配置"
    local uuid=
    if usePrevious UUID "${currentUUID}"; then
        uuid=${currentUUID}
    else
        read -r -p "请输入 UUID [回车随机生成]:" uuid || return 1
        [[ -n "${uuid}" ]] || uuid=$(/etc/v2ray-agent/xray/xray uuid) || return 1
    fi

    # log
    if [[ ! -f "/etc/v2ray-agent/xray/conf/00_log.json" ]]; then

        cat <<EOF >/etc/v2ray-agent/xray/conf/00_log.json || return 1
{
  "log": {
    "error": "/etc/v2ray-agent/xray/error.log",
    "loglevel": "warning",
    "dnsLog": false
  }
}
EOF
    fi

    if [[ ! -f "/etc/v2ray-agent/xray/conf/12_policy.json" ]]; then

        cat <<EOF >/etc/v2ray-agent/xray/conf/12_policy.json || return 1
{
  "policy": {
      "levels": {
          "0": {
              "handshake": $((1 + RANDOM % 4)),
              "connIdle": $((250 + RANDOM % 51))
          }
      }
  }
}
EOF
    fi

    addXrayOutbound "z_direct_outbound" || return 1
    # dns
    if [[ ! -f "/etc/v2ray-agent/xray/conf/11_dns.json" ]]; then
        cat <<EOF >/etc/v2ray-agent/xray/conf/11_dns.json || return 1
{
    "dns": {
        "servers": [
          "localhost"
        ]
  }
}
EOF
    fi

    initXrayXHTTPTLSPort "$1" || return 1
    if [[ ${selectCustomInstallType} == *,1,* ]] &&
        [[ -z "${lastInstallationConfig}" || ${currentInstallProtocolType} != *,1,* ]]; then
        read -r -p "请输入 H3 直连目标速度（Mbps）[回车默认 50，填 0 不设置]:" xhttpH3Up || return 1
        xhttpH3Up=${xhttpH3Up:-50}
        isNumber "${xhttpH3Up}" || {
            echoContent red " ---> 请输入整数Mbps"
            return 1
        }
    fi
    buildXrayXHTTPConfig "${xHTTPTLSPort}" "${domain}" "${customPath}" "${uuid}" "${selectCustomInstallType}" "${xhttpH3Up}" >"${inboundConfig}" || return 1
}

# 两种格式共用节点参数，直接追加到本次发布的临时文件。
appendNode() {
    local mode=packet-up
    [[ $3 == h3 ]] && mode=auto
    local args=("$1" "${xrayVLESSXHTTPTLSPort}" "${currentUUID}" "${currentHost}" "${currentPath}xHTTP" "${mode}" "$2" "$3")
    buildVLESSXHTTPTLSURI "${args[@]}" >>"$4" || return 1
    buildMihomoXHTTPTLSNode "${args[@]}" >>"$5"
}

readSetting() {
    local value=
    [[ ! -s "$1" ]] || IFS= read -r value <"$1"
    printf '%s' "${value%$'\r'}"
}

writeLocalNodes() {
    local tag direct cdn
    tag=$(readSetting /etc/v2ray-agent/nodeTag)
    tag=${tag:-${currentUUID%%-*}}
    if [[ ${currentInstallProtocolType} == *,2,* ]]; then
        cdn=$(readSetting /etc/v2ray-agent/cdn)
        cdn=${cdn:-${currentHost}}
        appendNode "${cdn}" "${tag}_cdn1" h2 "$@" || return 1
        appendNode "${cdn}" "${tag}_cdn1_h3" h3 "$@" || return 1
        tag+=_h3
    fi
    if [[ ${currentInstallProtocolType} == *,1,* ]]; then
        direct=$(readSetting /etc/v2ray-agent/xhttp-direct-address)
        [[ -n "${direct}" ]] || direct=$(getPublicIP)
        [[ -n "${direct}" ]] || { echoContent red " ---> 无法获取 H3 直连地址"; return 1; }
        appendNode "${direct}" "${tag}" h3 "$@" || return 1
    fi
}
unInstall() {
    if ! confirm "是否确认卸载安装内容？"; then
        echoContent green " ---> 已取消"
        return 0
    fi
    echoContent yellow " ---> 脚本不会删除acme相关配置，删除请手动执行 [rm -rf /root/.acme.sh]"
    removeCoreService xhttp-subscribe || {
        echoContent red " ---> HTTPS订阅服务清理失败，已停止卸载"
        return 1
    }
    removeCoreService xray || {
        echoContent red " ---> Xray service清理失败，已停止卸载"
        return 1
    }
    removeCronTLS || return 1
    rm -rf /etc/v2ray-agent || return 1
    rm -f /usr/bin/xasma /usr/sbin/xasma || return 1
    echoContent green " ---> 卸载快捷方式完成"
    echoContent green " ---> 卸载 xhttp-agent 完成"
}

checkLog() {
    if [[ -z "${configPath}" ]]; then
        echoContent red " ---> 没有检测到安装目录，请执行脚本安装内容"
        return 1
    fi
    local logStatus=false
    if grep -q "access" ${configPath}00_log.json; then
        logStatus=true
    fi

    echoContent skyBlue "\n查看日志"
    echoContent red "\n=============================================================="
    echoContent yellow "# 建议仅调试时打开access日志\n"

    if [[ "${logStatus}" == "false" ]]; then
        echoContent yellow "1.打开access日志"
    else
        echoContent yellow "1.关闭access日志"
    fi

    echoContent yellow "2.监听access日志"
    echoContent yellow "3.监听error日志"
    echoContent yellow "4.查看证书定时任务日志"
    echoContent yellow "5.查看证书安装日志"
    echoContent yellow "6.清空日志"
    echoContent red "=============================================================="

    read -r -p "请选择 [回车取消]:" selectAccessLogType || return 1
    local configPathLog=${configPath//conf\//}

    case ${selectAccessLogType} in
    1)
        if [[ "${logStatus}" == "false" ]]; then
            cat <<EOF >${configPath}00_log.json || return 1
{
  "log": {
    "access":"${configPathLog}access.log",
    "error": "${configPathLog}error.log",
    "loglevel": "debug"
  }
}
EOF
        else
            cat <<EOF >${configPath}00_log.json || return 1
{
  "log": {
    "error": "${configPathLog}error.log",
    "loglevel": "warning"
  }
}
EOF
        fi

        reloadCore || return 1
        echoContent green " ---> 日志设置已更新"
        ;;
    2)
        tail -f "${configPathLog}access.log"
        ;;
    3)
        tail -f "${configPathLog}error.log"
        ;;
    4)
        if [[ ! -f "/etc/v2ray-agent/crontab_tls.log" ]]; then
            touch /etc/v2ray-agent/crontab_tls.log
        fi
        tail -n 100 /etc/v2ray-agent/crontab_tls.log
        ;;
    5)
        tail -n 100 /etc/v2ray-agent/tls/acme.log
        ;;
    6)
        echo >"${configPathLog}access.log" || return 1
        echo >"${configPathLog}error.log"
        ;;
    '') return 0 ;;
    *) echoContent red " ---> 选择无效"; return 1 ;;
    esac
}

# 脚本快捷方式
aliasInstall() {
    if [[ -f "$HOME/install.sh" ]] && [[ -d "/etc/v2ray-agent" ]] && grep <"$HOME/install.sh" -q "作者：qihang518887"; then
        mv "$HOME/install.sh" /etc/v2ray-agent/install.sh || return 1
    fi
    [[ -f "/etc/v2ray-agent/install.sh" ]] || return 0
    chmod 700 /etc/v2ray-agent/install.sh || return 1

    local xasmaPath=
    if [[ -d "/usr/bin/" ]]; then
        xasmaPath=/usr/bin/xasma
    elif [[ -d "/usr/sbin" ]]; then
        xasmaPath=/usr/sbin/xasma
    fi
    if [[ -n "${xasmaPath}" && ! -e "${xasmaPath}" && ! -L "${xasmaPath}" ]]; then
        ln -s /etc/v2ray-agent/install.sh "${xasmaPath}" || return 1
        echoContent green "快捷方式创建成功，可执行[xasma]重新打开脚本"
    fi
}

reloadCore() {
    handleXray stop && handleXray start
}

# 未选择的模式不问地址，只有直连地址留空时才查询公网 IP。
saveSetting() {
    local file=/etc/v2ray-agent/$1 label=$2 fallback=$3 value
    value=$(readSetting "${file}")
    if ! usePrevious "${label}" "${value}"; then
        read -r -p "请输入${label} [回车使用 ${fallback:-公网 IP}]:" value || return 1
        value=${value:-${fallback}}
        if [[ -z ${value} ]]; then
            value=$(getPublicIP) || { echoContent red " ---> 无法获取公网 IP，请手动填写直连地址"; return 1; }
        fi
        printf '%s\n' "${value}" >"${file}" || return 1
    fi
    echoContent green " ---> ${label}：${value}"
}

setupXHTTPSubscriptionAddresses() {
    echoContent skyBlue "\n本机标识与节点地址"
    saveSetting nodeTag 本机标识 "${domain}" || return 1
    if [[ ${selectCustomInstallType} == *,1,* ]]; then
        saveSetting xhttp-direct-address 'H3 直连 IP/域名' '' || return 1
    fi
    if [[ ${selectCustomInstallType} == *,2,* ]]; then
        saveSetting cdn 'CDN 优选地址' "${domain}" || return 1
    fi
}

# Xray-core个性化安装
customXrayInstall() {
    echoContent skyBlue "\n========================个性化安装============================"
    echoContent yellow "1.H3直连"
    echoContent yellow "2.CDN(H2+H3)"
    read -r -p "请选择（可多选，英文逗号分隔）[回车取消]:" selectCustomInstallType || return 1
    [[ -n ${selectCustomInstallType} ]] || return 0
    echoContent skyBlue "--------------------------------------------------------------"
    if [[ ! "${selectCustomInstallType}" =~ ^(1|2|1,2|2,1)$ ]]; then
        echoContent red " ---> 请选择 1、2 或 1,2（英文逗号分隔）"
        return 1
    fi
    selectCustomInstallType=",${selectCustomInstallType},"
    readLastInstallationConfig
    local subscriptionPort
    subscriptionPort=$(readSubscribePort)
    if [[ "${subscriptionPort}" != 8443 ]] && ! confirm "是否沿用订阅端口 ${subscriptionPort}（否则恢复 8443）？"; then
        subscriptionPort=8443
    fi
    unInstallSubscribe || return 1
    installTools || return 1
    initTLSDomain || return 1
    installTLS || return 1
    randomPathFunction || return 1

    # 安装Xray
    handleXray stop || return 1
    installXray || return 1
    installXrayService || return 1
    initXrayConfig "${subscriptionPort}" || return 1
    handleXray start || return 1
    installCronTLS || return 1
    setupXHTTPSubscriptionAddresses || return 1
    readXrayConfig || return 1
    showSubscription "${subscriptionPort}"
}

# 查看订阅：每次都从配置重建
showSubscription() {
    subscribe "$@" || return 1
    printSubscription
}

printSubscription() {
    echoContent skyBlue "=============================================================="
    echoContent skyBlue "\nMihomo HTTPS 订阅"
    echoContent gray "本地文件：/etc/v2ray-agent/subscribe/http/s/clashMeta/${subMd5}"
    echoContent gray "订阅链接（请妥善保管，链接本身即访问凭证）："
    echoContent brightGreen "https://${currentHost}:$(readSubscribePort)/s/clashMeta/${subMd5}"
}

unInstallSubscribe() {
    removeCoreService xhttp-subscribe || return 1
    rm -rf /etc/v2ray-agent/subscribe
}

# 编辑候选列表；发布和校验均成功后才替换正式列表。
addSubscribeMenu() (
    local candidate action index url existing
    local urls=()
    if [[ -f ${remoteList} ]]; then
        while IFS= read -r url || [[ -n ${url} ]]; do
            url=${url%$'\r'}
            [[ -n ${url} ]] || continue
            urls+=("${url}")
            printf '%d: %s\n' "${#urls[@]}" "${url}"
        done <"${remoteList}" || return 1
    fi
    if (( ! ${#urls[@]} )); then echoContent yellow " ---> 尚未添加其他订阅"; fi
    echoContent yellow "1.添加\n2.移除"
    read -r -p "请选择 [回车取消]:" action || return 1
    case ${action} in
    1)
        echoContent skyBlue "示例：https://example.com:$(readSubscribePort)/s/clashMeta/<md5>"
        read -r -p "请输入远端订阅地址 [回车取消]:" url || return 1
        [[ -n ${url} ]] || return 0
        for existing in "${urls[@]}"; do
            if [[ ${existing} == "${url}" ]]; then
                echoContent yellow " ---> 此订阅已添加"
                return 0
            fi
        done
        urls+=("${url}")
        ;;
    2)
        (( ${#urls[@]} )) || return 0
        read -r -p "请选择要删除的订阅编号 [回车取消]:" index || return 1
        [[ -n ${index} ]] || return 0
        if [[ ! ${index} =~ ^[1-9][0-9]*$ ]] || (( index > ${#urls[@]} )); then
            echoContent red " ---> 订阅编号无效"
            return 1
        fi
        unset 'urls[index-1]'
        ;;
    '') return 0 ;;
    *) echoContent red " ---> 选择无效"; return 1 ;;
    esac
    mkdir -p "${remoteList%/*}" || return 1
    candidate=$(mktemp "${remoteList}.XXXXXX") || return 1
    trap 'rm -f "${candidate}"' EXIT
    if (( ${#urls[@]} )); then printf '%s\n' "${urls[@]}" >"${candidate}" || return 1; fi
    subscribe '' "${candidate}" || return 1
    echoContent green " ---> 远端订阅列表已更新"
)

# 修改订阅服务监听端口（复用服务定义作为唯一持久化来源）
changeSubscribePort() {
    local currentPort newPort
    currentPort=$(readSubscribePort)
    echoContent skyBlue "\n===================== 修改订阅端口 ======================="
    echoContent yellow "当前端口：${currentPort}"
    read -r -p "请输入新端口 [1-65535，回车取消]:" newPort || return 1
    if [[ -z "${newPort}" ]]; then
        echoContent green " ---> 已取消"
        return 0
    fi
    if [[ ! ${newPort} =~ ^[0-9]{1,5}$ ]]; then
        echoContent red " ---> 端口范围应为 1-65535"
        return 1
    fi
    newPort=$((10#${newPort}))
    if (( newPort == currentPort )); then
        echoContent green " ---> 端口未变化"
        return 0
    fi
    if [[ "${newPort}" == "${xrayVLESSXHTTPTLSPort}" ]]; then
        echoContent red " ---> 该端口与 Xray 端口 ${xrayVLESSXHTTPTLSPort} 冲突"
        return 1
    fi
    checkPort "${newPort}" || return 1
    if [[ ! -s /etc/v2ray-agent/subscribe/http/s/clashMeta/${subMd5} ]]; then
        # 首次发布没有可供旧端口校验的文件。拉取失败时不要触碰服务。
        showSubscription "${newPort}" && return 0
        if [[ $(readSubscribePort) != "${currentPort}" ]]; then
            installSubscriptionHTTPService "${currentPort}" && handleSubscriptionHTTPS restart ||
                echoContent red " ---> 原端口 ${currentPort} 恢复失败，请检查订阅服务"
        fi
        return 1
    fi
    if ! activateSubscription "${newPort}"; then
        if activateSubscription "${currentPort}"; then
            echoContent yellow " ---> 已恢复订阅端口 ${currentPort}"
        else
            echoContent red " ---> 原端口 ${currentPort} 恢复失败，请检查订阅服务"
        fi
        return 1
    fi
    echoContent green " ---> 订阅端口已修改为 ${newPort}"
    printSubscription
}

# 订阅二级菜单
subscribeMenu() {
    if [[ -z ${configPath} ]]; then
        echoContent red " ---> 未安装 Xray"
        return 1
    fi
    echoContent red "\n=============================================================="
    echoContent yellow "2.订阅"
    echoContent yellow "2.1查看订阅"
    echoContent yellow "2.2添加其他订阅"
    echoContent yellow "2.3修改端口（当前端口：$(readSubscribePort)）"
    echoContent red "=============================================================="
    read -r -p "请选择 [回车取消]:" selectSubscribeType || return 1
    case ${selectSubscribeType} in
    2.1) showSubscription ;;
    2.2) addSubscribeMenu ;;
    2.3) changeSubscribePort ;;
    '') return 0 ;;
    *) echoContent red " ---> 选择无效"; return 1 ;;
    esac
}

# 订阅
subscribe() (
    umask 022
    local publishedDir=/etc/v2ray-agent/subscribe
    local port=${1:-$(readSubscribePort)} list=${2:-${remoteList}}
    local subscribePublishPath publishBackup status vlessFile clashFile
    if [[ ${coreInstallType} != 1 || -z ${subMd5} ]]; then
        echoContent red " ---> 当前未安装可生成订阅的 Xray 服务"
        return 1
    fi
    subscribePublishPath=$(mktemp -d "${publishedDir}.new.XXXXXX") || return 1
    publishBackup="${subscribePublishPath}.previous"
    trap '
        status=$?
        if [[ ${status} -ne 0 && -d "${publishBackup}" ]]; then
            if rm -rf "${publishedDir}" && mv "${publishBackup}" "${publishedDir}"; then
                handleSubscriptionHTTPS restart || echoContent red " ---> 旧订阅目录已恢复，服务重启失败"
            else
                echoContent red " ---> 恢复失败，备份保留在 ${publishBackup}"
            fi
        elif [[ ${status} -eq 0 ]]; then
            rm -rf "${publishBackup}"
        fi
        rm -rf "${subscribePublishPath}"
        exit "${status}"
    ' EXIT
    mkdir -p "${subscribePublishPath}/"{default,http/s/clashMeta} || return 1
    vlessFile="${subscribePublishPath}/default/${subMd5}"
    clashFile="${subscribePublishPath}/http/s/clashMeta/${subMd5}"
    printf 'proxies:\n' >"${clashFile}" || return 1
    writeLocalNodes "${vlessFile}" "${clashFile}" || return 1
    if [[ -s ${list} ]]; then
        updateRemoteSubscribe "${list}" "${vlessFile}" "${clashFile}" || return 1
    fi
    base64 -w 0 "${vlessFile}" >"${vlessFile}.b64" || return 1
    mv -f "${vlessFile}.b64" "${vlessFile}" || return 1
    cat >>"${clashFile}" <<'EOF' || return 1
mode: rule
geox-url:
  geosite: "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geosite.dat"
dns:
  enable: true
  respect-rules: true
  enhanced-mode: fake-ip
  fake-ip-range: 198.18.0.1/16
  fake-ip-filter-mode: blacklist
  fake-ip-filter:
    - '*.lan'
    - '*.local'
    - localhost
    - '*.localhost'
    - '*.home.arpa'
  default-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  nameserver:
    - https://cloudflare-dns.com/dns-query
    - https://dns.google/dns-query
  proxy-server-nameserver:
    - 223.5.5.5
    - 119.29.29.29
  direct-nameserver:
    - 223.5.5.5
    - 119.29.29.29
rule-providers:
  ai-global:
    type: http
    behavior: classical
    url: https://cdn.jsdelivr.net/gh/VPSDance/ai-proxy-rules@main/rules/clash/global.yaml
    path: ./ruleset/ai-global.yaml
    interval: 86400
proxy-groups:
  - name: 海外
    type: select
    include-all-proxies: true
  - name: Google
    type: select
    include-all-proxies: true
    proxies:
      - 海外
  - name: AI
    type: select
    include-all-proxies: true
    proxies:
      - 海外
  - name: TikTok
    type: select
    include-all-proxies: true
    proxies:
      - 海外
rules:
  - GEOSITE,google,Google
  - GEOSITE,tiktok,TikTok
  - RULE-SET,ai-global,AI
  - GEOSITE,cn,DIRECT
  - GEOIP,CN,DIRECT,no-resolve
  - MATCH,海外
EOF
    chmod 700 "${subscribePublishPath}/default" || return 1
    chmod 755 "${subscribePublishPath}" || return 1
    if [[ -d ${publishedDir} ]]; then
        mv "${publishedDir}" "${publishBackup}" || return 1
    fi
    mv "${subscribePublishPath}" "${publishedDir}" || return 1
    activateSubscription "${port}" || return 1
    if [[ ${list} != "${remoteList}" ]]; then
        mv -f "${list}" "${remoteList}" || return 1
    fi
)

updateRemoteSubscribe() {
    local url content nodes index=0
    while IFS= read -r url || [[ -n ${url} ]]; do
        url=${url%$'\r'}
        [[ -n ${url} ]] || continue
        ((++index))
        if [[ ! ${url} =~ ^https?://[^[:space:]]+/s/(clashMeta|default)/[^[:space:]]+$ ]]; then
            echoContent red " ---> 第 ${index} 个远端订阅地址无效"
            return 1
        fi
        content=$(curl -fsL -- "${url}") || {
            echoContent red " ---> 第 ${index} 个远端订阅拉取失败"
            return 1
        }
        if [[ ${url} == */s/clashMeta/* ]]; then
            nodes=$(awk '
                /^proxies:[[:space:]]*$/ { inProxies=1; next }
                inProxies && /^[^[:space:]]/ { exit }
                inProxies { print }
            ' <<<"${content}")
            if grep -qE '^[[:space:]]+-[[:space:]]+' <<<"${nodes}"; then
                printf '%s\n' "${nodes}" >>"$3" || return 1
                continue
            fi
        elif nodes=$(base64 -d <<<"${content}" 2>/dev/null) && grep -q '^vless://' <<<"${nodes}"; then
            printf '%s\n' "${nodes}" >>"$2" || return 1
            continue
        fi
        echoContent red " ---> 第 ${index} 个远端订阅无可用节点"
        return 1
    done <"$1"
}

initXrayXHTTPTLSPort() {
    local reserved=$1 attempts
    xHTTPTLSPort=
    if usePrevious 'XHTTP 端口' "${xrayVLESSXHTTPTLSPort}"; then
        xHTTPTLSPort=${xrayVLESSXHTTPTLSPort}
    fi
    while :; do
        if [[ -z ${xHTTPTLSPort} ]]; then
            read -r -p "请输入 XHTTP TLS 公网端口 [回车随机 10000-30000]:" xHTTPTLSPort || return 1
        fi
        if [[ -z ${xHTTPTLSPort} ]]; then
            for ((attempts=0; attempts<20; attempts++)); do
                xHTTPTLSPort=$((RANDOM % 20001 + 10000))
                [[ ${xHTTPTLSPort} != "${reserved}" ]] && checkPort "${xHTTPTLSPort}" "${selectCustomInstallType}" && break 2
            done
            echoContent red " ---> 未找到可用的随机端口"
            return 1
        fi
        if [[ ${xHTTPTLSPort} =~ ^[0-9]{1,5}$ ]] && (( 10#${xHTTPTLSPort} == reserved )); then
            echoContent red " ---> ${reserved} 已预留给 HTTPS 订阅，请更换端口"
        elif checkPort "${xHTTPTLSPort}" "${selectCustomInstallType}"; then
            xHTTPTLSPort=$((10#${xHTTPTLSPort}))
            break
        fi
        xHTTPTLSPort=
    done
    if [[ ${selectCustomInstallType} == *,2,* ]]; then allowPort "${xHTTPTLSPort}" || return 1; fi
    if [[ ${selectCustomInstallType} == *,1,* ]]; then allowPort "${xHTTPTLSPort}" udp || return 1; fi
    echoContent yellow "\n ---> XHTTP端口: ${xHTTPTLSPort}"
}
# 更新脚本
updateXHTTPAgent() {
    echoContent skyBlue "\n更新 xhttp-agent 脚本"
    local scriptTemp
    scriptTemp=$(mktemp /etc/v2ray-agent/.install.XXXXXX) || return 1
    if ! wget -q -O "${scriptTemp}" "https://raw.githubusercontent.com/qihang518887/xhttp-agent/main/install.sh" ||
        [[ ! -s "${scriptTemp}" ]] || ! bash -n "${scriptTemp}"; then
        rm -f "${scriptTemp}"
        echoContent red " ---> 脚本下载或校验失败，保留当前版本"
        return 1
    fi
    if ! chmod 700 "${scriptTemp}" || ! mv -f "${scriptTemp}" /etc/v2ray-agent/install.sh; then
        rm -f "${scriptTemp}"
        return 1
    fi

    echoContent green "\n ---> 更新完毕"
    echoContent yellow " ---> 请手动执行[xasma]重新打开脚本"
    echoContent yellow "如更新不成功，请手动执行下面命令\n"
    echoContent skyBlue "wget -O /root/install.sh https://raw.githubusercontent.com/qihang518887/xhttp-agent/main/install.sh && chmod 700 /root/install.sh && sh /root/install.sh"
    echo
}

menu() {
    cd "$HOME" || return 1
    echoContent red "\n=============================================================="
    echoContent green "作者：qihang518887"
    echoContent green "Github：https://github.com/qihang518887/xhttp-agent"
    echoContent green "描述：Xray VLESS + XHTTP + TLS\c"
    showInstallStatus
    echoContent red "\n=============================================================="
    echoContent yellow "1.安装"
    echoContent yellow "2.订阅"
    echoContent yellow "3.证书管理"
    echoContent yellow "4.core管理"
    echoContent yellow "5.更新脚本"
    echoContent yellow "6.卸载脚本"
    echoContent red "=============================================================="
    mkdirTools || return 1
    aliasInstall || return 1
    read -r -p "请选择 [回车取消]:" selectInstallType || return 1
    case ${selectInstallType} in
    1) customXrayInstall ;;
    2) subscribeMenu ;;
    3) renewalTLS ;;
    4) xrayVersionManageMenu ;;
    5) updateXHTTPAgent ;;
    6) unInstall ;;
    '') return 0 ;;
    *) echoContent red " ---> 选择无效"; return 1 ;;
    esac
}

if [[ "${cronName}" == RenewTLS ]]; then
    renewalTLS
else
    menu
fi
