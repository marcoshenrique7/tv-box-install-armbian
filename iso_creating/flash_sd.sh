#!/usr/bin/env bash
#
# flash_sd.sh - Grava uma imagem (.img ou .img.xz) em um cartão SD com segurança.
#
# Serve para dois casos do projeto:
#   1) gravar o Multitool (multitool.img) no cartão SD;
#   2) testar o boot de uma imagem Armbian (ex.: a gerada pelo make_image.sh)
#      pelo cartão SD, antes de gravar na eMMC.
#
# Uso (como root/sudo):
#   sudo ./flash_sd.sh IMAGEM [DISPOSITIVO] [opções]
#
# Opções:
#   -s HASH   SHA256 esperado do arquivo de imagem (opcional)
#   -a ARQ    depois de gravar o Multitool, copia ARQ (ex.: imagem .img.xz)
#             para a pasta "imagens" do cartão
#   -F        permite dispositivos que não parecem removíveis (nunca o disco do sistema)
#   -h        esta ajuda
#
# Sem DISPOSITIVO, o script lista os candidatos e pergunta qual usar.
# Antes de gravar, você precisa digitar o caminho do dispositivo para confirmar.

set -Eeuo pipefail

SHA="" ; EXTRA="" ; FORCAR=0
IMG="" ; DEV="" ; TMP=""

die()  { echo "ERRO: $*" >&2; exit 1; }
info() { echo "==> $*"; }
warn() { echo "AVISO: $*" >&2; }
uso()  { sed -n '3,21p' "$0" | sed 's/^# \{0,1\}//'; }

limpar() { set +e; [[ -n "$TMP" ]] && rm -rf "$TMP"; }
trap limpar EXIT

POSICIONAIS=()
while (( $# )); do
  case "$1" in
    -s) [[ $# -ge 2 ]] || die "-s precisa de um valor"; SHA="${2,,}"; shift 2 ;;
    -a) [[ $# -ge 2 ]] || die "-a precisa de um valor"; EXTRA="$2"; shift 2 ;;
    -F) FORCAR=1; shift ;;
    -h|--help) uso; exit 0 ;;
    -*) uso; die "opção inválida: $1" ;;
    *)  POSICIONAIS+=("$1"); shift ;;
  esac
done
(( ${#POSICIONAIS[@]} >= 1 && ${#POSICIONAIS[@]} <= 2 )) || { uso; die "informe a IMAGEM e, opcionalmente, o DISPOSITIVO"; }
IMG="${POSICIONAIS[0]}"
DEV="${POSICIONAIS[1]:-}"

[[ $EUID -eq 0 ]] || die "execute com sudo"
for c in lsblk dd cmp sha256sum blockdev wipefs findmnt; do
  command -v "$c" >/dev/null || die "comando não encontrado: $c"
done
[[ -f "$IMG" ]] || die "imagem não encontrada: $IMG"
[[ -z "$EXTRA" || -f "$EXTRA" ]] || die "arquivo do -a não encontrado: $EXTRA"

# ---------- dispositivo ----------
# candidato: disco removível, USB ou leitor mmcblk; nunca o que contém o sistema
eh_candidato() {
  local d="$1" tipo rm tran
  tipo=$(lsblk -dno TYPE "$d" 2>/dev/null || true)
  [[ "$tipo" == "disk" ]] || return 1
  rm=$(lsblk -dno RM "$d" | tr -d ' ')
  tran=$(lsblk -dno TRAN "$d" | tr -d ' ')
  [[ "$rm" == "1" || "$tran" == "usb" || "$d" == /dev/mmcblk* ]]
}

eh_disco_do_sistema() {
  local d="$1" mp
  while read -r mp; do
    [[ "$mp" =~ ^(/|/boot|/boot/efi|/home|/usr|/var|\[SWAP\])$ ]] && return 0
  done < <(lsblk -rno MOUNTPOINT "$d")
  return 1
}

if [[ -z "$DEV" ]]; then
  echo "Dispositivos que parecem cartão SD/pendrive:"
  achou=0
  while read -r d; do
    if eh_candidato "$d" && ! eh_disco_do_sistema "$d"; then
      lsblk -dpno NAME,SIZE,MODEL,TRAN "$d"; achou=1
    fi
  done < <(lsblk -dpno NAME)
  (( achou )) || die "nenhum candidato encontrado (insira o cartão ou use -F com o dispositivo)"
  read -r -p "Digite o dispositivo (ex.: /dev/sdb): " DEV
fi

[[ -b "$DEV" ]] || die "não é um dispositivo de bloco: $DEV"
[[ "$(lsblk -dno TYPE "$DEV")" == "disk" ]] || die "$DEV não é um disco inteiro (use /dev/sdX, não /dev/sdX1)"
! eh_disco_do_sistema "$DEV" || die "$DEV contém o sistema em uso; recusado"
if ! eh_candidato "$DEV" && (( ! FORCAR )); then
  die "$DEV não parece removível. Se tiver certeza, use -F"
fi

# ---------- imagem ----------
TMP=$(mktemp -d)
if [[ "$IMG" == *.xz ]]; then
  command -v xz >/dev/null || die "xz não encontrado"
  info "Conferindo o arquivo (xz -t)"
  xz -t "$IMG" || die "arquivo .xz corrompido"
  info "Descomprimindo para um arquivo temporário"
  xz -dc "$IMG" > "$TMP/imagem.img"
  ORIGEM="$TMP/imagem.img"
else
  ORIGEM="$IMG"
fi
if [[ -n "$SHA" ]]; then
  info "Conferindo o SHA256"
  echo "$SHA  $IMG" | sha256sum -c - || die "SHA256 não confere"
else
  warn "sem -s HASH: o SHA256 não foi conferido"
fi

TAM_IMG=$(stat -c %s "$ORIGEM")
TAM_DEV=$(blockdev --getsize64 "$DEV")
(( TAM_DEV >= TAM_IMG )) || die "o cartão ($TAM_DEV bytes) é menor que a imagem ($TAM_IMG bytes)"

# ---------- confirmação ----------
echo
echo "Vai ser APAGADO e regravado:"
lsblk -o NAME,SIZE,MODEL,TRAN,FSTYPE,LABEL,MOUNTPOINT "$DEV"
if (( TAM_DEV > 128 * 1024 * 1024 * 1024 )); then
  warn "$DEV tem mais de 128 GB: confira se é mesmo o cartão SD"
fi
echo
read -r -p "Para confirmar, digite o dispositivo ($DEV): " resposta
[[ "$resposta" == "$DEV" ]] || die "confirmação diferente; nada foi gravado"

# ---------- gravação ----------
info "Desmontando partições de $DEV"
while read -r p; do
  if findmnt -rn "$p" >/dev/null; then umount "$p"; fi
done < <(lsblk -lnpo NAME,TYPE "$DEV" | awk '$2=="part"{print $1}')
wipefs -a "$DEV" >/dev/null

info "Gravando $IMG em $DEV"
dd if="$ORIGEM" of="$DEV" bs=4M conv=fsync status=progress
sync
blockdev --flushbufs "$DEV"

info "Verificando a gravação (lendo de volta $TAM_IMG bytes)"
if dd if="$DEV" bs=4M iflag=direct,count_bytes count="$TAM_IMG" status=none | cmp -n "$TAM_IMG" - "$ORIGEM"; then
  info "Verificação OK: o cartão é idêntico à imagem"
else
  die "a verificação falhou: o cartão pode estar com defeito. Tente outro cartão"
fi

# ---------- copiar arquivo extra para a pasta "imagens" do Multitool ----------
if [[ -n "$EXTRA" ]]; then
  info "Copiando $EXTRA para a pasta imagens do cartão"
  partprobe "$DEV" 2>/dev/null || true
  udevadm settle 2>/dev/null || sleep 2
  mnt=$(mktemp -d -p "$TMP")
  copiado=0
  while read -r p; do
    if mount "$p" "$mnt" 2>/dev/null; then
      for pasta in imagens images; do
        if [[ -d "$mnt/$pasta" ]]; then
          cp -v -- "$EXTRA" "$mnt/$pasta/" && copiado=1
          break
        fi
      done
      sync
      umount "$mnt"
    fi
    if (( copiado )); then break; fi
  done < <(lsblk -lnpo NAME,TYPE "$DEV" | awk '$2=="part"{print $1}')
  if (( copiado )); then
    info "Arquivo copiado"
  else
    warn "não achei a pasta 'imagens' no cartão; copie o arquivo manualmente"
  fi
fi

sync
info "Pronto. Pode remover o cartão."
