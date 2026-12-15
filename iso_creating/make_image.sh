#!/usr/bin/env bash
#
# make_image.sh - Gera uma imagem Armbian personalizada (.img.xz) para TV Box RK322x.
#
# Automatiza o guia iso_creating.md: parte da imagem oficial limpa e copia para
# dentro dela SÓ as configurações (APT, driver Wi-Fi, armbianEnv.txt e,
# opcionalmente, o perfil de Wi-Fi). Nada de senhas, chaves SSH ou pacotes.
#
# Uso (como root/sudo):
#   sudo ./make_image.sh -i BASE.img.xz -t USUARIO@IP_DA_TVBOX [opções]
#   sudo ./make_image.sh -i BASE.img.xz -d PASTA_COM_ETC       [opções]
#
# Opções:
#   -i ARQ   imagem base oficial (.img.xz)                          (obrigatório)
#   -t ALVO  busca os arquivos na TV Box por SSH (USUARIO@IP)       (use -t OU -d)
#   -d DIR   pasta já com os arquivos, no formato DIR/etc/...       (use -t OU -d)
#   -w NOME  nome do perfil Wi-Fi em /etc/NetworkManager/system-connections
#            (ex.: MinhaRede.nmconnection). Sem -w, a imagem sai SEM Wi-Fi.
#   -o ARQ   arquivo de saída        (padrão: Armbian_RK3228A_legacy_custom.img.xz)
#   -s HASH  SHA256 esperado da imagem base (recomendado)
#   -h       esta ajuda
#
# Variáveis opcionais: OVERLAYS_LINE e USBQUIRKS_LINE (linhas do armbianEnv.txt).

set -Eeuo pipefail

OVERLAYS_LINE="${OVERLAYS_LINE:-overlays=emmc led-conf1}"
USBQUIRKS_LINE="${USBQUIRKS_LINE:-usbstoragequirks=0x2537:0x1066:u,0x2537:0x1068:u}"
ESPACO_MINIMO_GB=4

BASE="" ; TVBOX="" ; CFGDIR="" ; WIFI="" ; SHA=""
SAIDA="Armbian_RK3228A_legacy_custom.img.xz"
TMP="" ; MNT="" ; LOOP=""

die()  { echo "ERRO: $*" >&2; exit 1; }
info() { echo "==> $*"; }
warn() { echo "AVISO: $*" >&2; }
uso()  { sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//'; }

# ssh/scp precisam rodar com o usuário de quem chamou o sudo (chaves e known_hosts dele)
como_usuario() {
  if [[ -n "${SUDO_USER:-}" && "$SUDO_USER" != "root" ]]; then
    sudo -u "$SUDO_USER" "$@"
  else
    "$@"
  fi
}

limpar() {
  set +e
  if [[ -n "$MNT" ]] && mountpoint -q "$MNT"; then umount "$MNT"; fi
  if [[ -n "$LOOP" ]]; then losetup -d "$LOOP"; fi
  if [[ -n "$TMP" ]]; then rm -rf "$TMP"; fi
}
trap limpar EXIT

while getopts ":i:t:d:w:o:s:h" opt; do
  case "$opt" in
    i) BASE="$OPTARG" ;;
    t) TVBOX="$OPTARG" ;;
    d) CFGDIR="$OPTARG" ;;
    w) WIFI="$OPTARG" ;;
    o) SAIDA="$OPTARG" ;;
    s) SHA="${OPTARG,,}" ;;
    h) uso; exit 0 ;;
    :) die "a opção -$OPTARG precisa de um valor" ;;
    *) uso; die "opção inválida: -$OPTARG" ;;
  esac
done

# ---------- validações ----------
[[ $EUID -eq 0 ]] || die "execute com sudo (losetup e mount exigem root)"
[[ -n "$BASE" && -f "$BASE" ]] || die "informe a imagem base com -i (arquivo não encontrado)"
[[ -n "$TVBOX" || -n "$CFGDIR" ]] || die "informe a origem das configurações: -t USUARIO@IP ou -d PASTA"
[[ -z "$TVBOX" || -z "$CFGDIR" ]] || die "use -t OU -d, não os dois"
[[ -z "$CFGDIR" || -d "$CFGDIR" ]] || die "pasta não encontrada: $CFGDIR"
[[ "$WIFI" != */* ]] || die "-w deve ser só o NOME do arquivo, sem caminho"
for c in xz losetup mount umount sha256sum tar sed grep install mountpoint; do
  command -v "$c" >/dev/null || die "comando não encontrado: $c"
done
if [[ -n "$TVBOX" ]]; then
  for c in ssh scp; do command -v "$c" >/dev/null || die "comando não encontrado: $c"; done
fi
[[ ! -e "$SAIDA" ]] || die "o arquivo de saída já existe: $SAIDA (apague ou use -o)"

livre_gb=$(( $(df --output=avail -B1 "$PWD" | tail -1) / 1024 / 1024 / 1024 ))
(( livre_gb >= ESPACO_MINIMO_GB )) || die "pouco espaço em $PWD: ${livre_gb} GB livres (precisa de ~${ESPACO_MINIMO_GB} GB)"

TMP=$(mktemp -d -p "$PWD" .make_image.XXXXXX)
[[ -z "${SUDO_USER:-}" ]] || chown "$SUDO_USER" "$TMP"

# ---------- 1. conferir a imagem base ----------
info "Conferindo a integridade da imagem base (xz -t)"
xz -t "$BASE" || die "imagem base corrompida"
if [[ -n "$SHA" ]]; then
  info "Conferindo o SHA256 da imagem base"
  echo "$SHA  $BASE" | sha256sum -c - || die "SHA256 da imagem base não confere"
else
  warn "sem -s HASH: o SHA256 da imagem base não foi conferido"
fi

# ---------- 2. obter as configurações ----------
if [[ -n "$TVBOX" ]]; then
  info "Buscando as configurações na TV Box ($TVBOX); pode pedir a senha do sudo dela"
  remotos=(etc/apt/sources.list etc/modprobe.d/blacklist-rk322x-box.conf)
  [[ -z "$WIFI" ]] || remotos+=("etc/NetworkManager/system-connections/$WIFI")
  # só os arquivos necessários saem da TV Box (nunca shadow, chaves SSH etc.)
  cmd_remoto="sudo tar czf /tmp/tvbox-cfg.tgz -C / $(printf '%q ' "${remotos[@]}") && sudo chown \"\$(id -u):\$(id -g)\" /tmp/tvbox-cfg.tgz"
  como_usuario ssh -t "$TVBOX" "$cmd_remoto" || die "falha ao gerar o pacote na TV Box"
  if ! como_usuario scp "$TVBOX:/tmp/tvbox-cfg.tgz" "$TMP/tvbox-cfg.tgz"; then
    como_usuario ssh "$TVBOX" 'rm -f /tmp/tvbox-cfg.tgz' || true
    die "falha ao copiar o pacote da TV Box"
  fi
  como_usuario ssh "$TVBOX" 'rm -f /tmp/tvbox-cfg.tgz' || warn "apague /tmp/tvbox-cfg.tgz na TV Box manualmente"
  mkdir "$TMP/cfg"
  tar xzf "$TMP/tvbox-cfg.tgz" -C "$TMP/cfg"
  CFGDIR="$TMP/cfg"
fi

SRC_SOURCES="$CFGDIR/etc/apt/sources.list"
SRC_BLACKLIST="$CFGDIR/etc/modprobe.d/blacklist-rk322x-box.conf"
SRC_WIFI="$CFGDIR/etc/NetworkManager/system-connections/$WIFI"
[[ -f "$SRC_SOURCES"  ]] || die "não encontrei $SRC_SOURCES"
[[ -f "$SRC_BLACKLIST" ]] || die "não encontrei $SRC_BLACKLIST"
[[ -z "$WIFI" || -f "$SRC_WIFI" ]] || die "não encontrei o perfil Wi-Fi: $SRC_WIFI"
grep -q 'archive.debian.org' "$SRC_SOURCES" || warn "o sources.list não aponta para archive.debian.org; o apt update pode falhar no Buster"

# ---------- 3. montar a imagem ----------
info "Descomprimindo a imagem base"
xz -dc "$BASE" > "$TMP/imagem.img"
LOOP=$(losetup -fP --show "$TMP/imagem.img")
udevadm settle 2>/dev/null || sleep 1
[[ -b "${LOOP}p1" ]] || die "partição ${LOOP}p1 não apareceu (o losetup -P funciona neste sistema?)"
MNT=$(mktemp -d -p "$TMP" mnt.XXXXXX)
mount "${LOOP}p1" "$MNT"
[[ -f "$MNT/boot/armbianEnv.txt" && -d "$MNT/etc/apt" ]] || die "a imagem não tem o formato esperado (armbianEnv.txt / etc/apt)"

# ---------- 4. aplicar as configurações ----------
info "Aplicando as configurações na imagem"
install -m 644 "$SRC_SOURCES" "$MNT/etc/apt/sources.list"
printf 'Acquire::Check-Valid-Until "false";\n' > "$MNT/etc/apt/apt.conf.d/99archive-debian"
install -m 644 "$SRC_BLACKLIST" "$MNT/etc/modprobe.d/blacklist-rk322x-box.conf"

env_file="$MNT/boot/armbianEnv.txt"
# shellcheck disable=SC1003
sed -i -e '$a\' "$env_file"   # garante quebra de linha no fim, sem sobrescrever o arquivo
for linha in "$OVERLAYS_LINE" "$USBQUIRKS_LINE"; do
  chave="${linha%%=*}="
  if grep -q "^${chave}" "$env_file"; then
    warn "armbianEnv.txt já tem '${chave}'; mantive a linha da imagem"
  else
    echo "$linha" >> "$env_file"
  fi
done

if [[ -n "$WIFI" ]]; then
  destino="$MNT/etc/NetworkManager/system-connections"
  mkdir -p "$destino"
  install -m 600 -o root -g root "$SRC_WIFI" "$destino/$WIFI"
  sed -i '/^mac-address=/d' "$destino/$WIFI"   # não prende o perfil à placa de origem
fi

info "Resumo do que ficou na imagem"
echo "--- armbianEnv.txt";           cat "$env_file"
echo "--- sources.list";             cat "$MNT/etc/apt/sources.list"
echo "--- blacklist-rk322x-box.conf"; cat "$MNT/etc/modprobe.d/blacklist-rk322x-box.conf"
echo "--- system-connections";       ls -l "$MNT/etc/NetworkManager/system-connections" 2>/dev/null || echo "(vazio: imagem sem perfil Wi-Fi)"

# ---------- 5. desmontar e comprimir ----------
sync
umount "$MNT"; MNT=""
losetup -d "$LOOP"; LOOP=""

info "Comprimindo com xz -9e (demora alguns minutos)"
xz -9e -T0 -c "$TMP/imagem.img" > "$SAIDA.parcial"
xz -t "$SAIDA.parcial" || die "o arquivo comprimido falhou no teste de integridade"
mv "$SAIDA.parcial" "$SAIDA"
( cd "$(dirname "$SAIDA")" && sha256sum "$(basename "$SAIDA")" > "$(basename "$SAIDA").sha256" )
if [[ -n "${SUDO_USER:-}" ]]; then chown "$SUDO_USER" "$SAIDA" "$SAIDA.sha256"; fi

info "Pronta: $(du -h "$SAIDA" | cut -f1)  ->  $SAIDA"
cat "$SAIDA.sha256"
[[ -z "$WIFI" ]] || warn "a imagem contém a senha do Wi-Fi em texto: não publique em lugar público"
echo
echo "Próximos passos: teste o boot pelo cartão SD (flash_sd.sh) antes de gravar na eMMC pelo Multitool (opção 5)."
