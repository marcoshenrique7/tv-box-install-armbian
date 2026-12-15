# Scripts de automação

Scripts para automatizar duas tarefas do projeto: **gerar a imagem Armbian personalizada** e **gravar imagens em cartão SD** com segurança. Eles seguem os procedimentos já documentados em [`iso_creating`](../iso_creating/iso_creating.md) e no [README principal](../README.md).

| Script | Para que serve |
| --- | --- |
| `make_image.sh` | Gera a imagem personalizada (`.img.xz`) a partir da imagem oficial, copiando só as configurações (APT, driver Wi-Fi, `armbianEnv.txt` e, opcionalmente, o perfil de Wi-Fi). |
| `flash_sd.sh` | Grava uma imagem (`.img` ou `.img.xz`) em um cartão SD, confere a gravação e, se pedido, copia um arquivo para a pasta `imagens` do Multitool. |

> Os dois scripts precisam de um **PC com Linux** (ou WSL2) e de **`sudo`**, porque usam `losetup`, `mount` e acesso direto ao cartão.

---

## Antes de usar

### Requisitos

- PC com Linux e os comandos `xz`, `losetup`, `mount`, `sha256sum`, `tar`, `lsblk`, `dd` e `cmp` (já vêm na maioria das distribuições).
- Para o modo SSH do `make_image.sh`: `ssh` e `scp`, e uma TV Box já configurada (APT e Wi-Fi funcionando) e acessível pela rede.
- Cerca de **4 GB livres** na pasta onde o `make_image.sh` for executado.

### Permissão de execução

```bash
chmod +x make_image.sh flash_sd.sh
```

### Imagem base

Use a imagem **legacy 4.4.194** (a mesma do README principal):

```bash
wget https://armbian.tnahosting.net/archive/rk322x-box/archive/Armbian_21.05.1_Rk322x-box_buster_legacy_4.4.194.img.xz
sha256sum Armbian_21.05.1_Rk322x-box_buster_legacy_4.4.194.img.xz   # anote o valor para usar com -s
```

---

## `make_image.sh`

### O que ele faz

1. Confere a imagem base (`xz -t` e, se informado, o SHA256).
2. Obtém os arquivos de configuração: busca na TV Box por SSH (`-t`) ou lê de uma pasta (`-d`).
3. Descomprime a imagem e a monta com `losetup`.
4. Copia para dentro dela:
   - `/etc/apt/sources.list` (repositórios em `archive.debian.org`);
   - `/etc/apt/apt.conf.d/99archive-debian`;
   - `/etc/modprobe.d/blacklist-rk322x-box.conf` (libera o driver Wi-Fi);
   - duas linhas no `/boot/armbianEnv.txt` (`overlays` e `usbstoragequirks`), sem sobrescrever o arquivo;
   - o perfil de Wi-Fi, se `-w` for usado (permissão 600 e sem a linha `mac-address=`).
5. Desmonta, comprime com `xz -9e`, testa o arquivo gerado e cria o `.sha256`.

Nada de senhas, chaves SSH ou pacotes atualizados vai para a imagem. No modo SSH, **só os arquivos necessários** são trazidos da TV Box.

### Opções

| Opção | Descrição |
| --- | --- |
| `-i ARQ` | Imagem base oficial (`.img.xz`). **Obrigatório.** |
| `-t USUARIO@IP` | Busca as configurações na TV Box por SSH. Use `-t` **ou** `-d`. |
| `-d PASTA` | Pasta já com os arquivos no formato `PASTA/etc/...`. Use `-t` **ou** `-d`. |
| `-w NOME` | Nome do perfil Wi-Fi em `/etc/NetworkManager/system-connections` (ex.: `MinhaRede.nmconnection`). **Sem `-w`, a imagem sai sem Wi-Fi.** |
| `-o ARQ` | Arquivo de saída. Padrão: `Armbian_RK3228A_legacy_custom.img.xz`. |
| `-s HASH` | SHA256 esperado da imagem base (recomendado). |
| `-h` | Mostra a ajuda. |

Variáveis opcionais (para outra placa que não seja a RK3228A com eMMC e LED `led-conf1`):

| Variável | Padrão |
| --- | --- |
| `OVERLAYS_LINE` | `overlays=emmc led-conf1` |
| `USBQUIRKS_LINE` | `usbstoragequirks=0x2537:0x1066:u,0x2537:0x1068:u` |

### Exemplos

**Buscando na TV Box por SSH, com Wi-Fi:**

```bash
sudo ./make_image.sh \
  -i Armbian_21.05.1_Rk322x-box_buster_legacy_4.4.194.img.xz \
  -t usuario@10.10.10.201 \
  -w MinhaRede.nmconnection \
  -s HASH_SHA256_DA_IMAGEM_BASE
```

O script vai pedir a senha do `sudo` da TV Box. O perfil deve ser o da rede **2,4 GHz** (o chip SSV não funciona em 5 GHz).

**Usando uma pasta já preparada (sem SSH):**

```bash
sudo ./make_image.sh \
  -i Armbian_21.05.1_Rk322x-box_buster_legacy_4.4.194.img.xz \
  -d ~/tvbox \
  -w MinhaRede.nmconnection
```

A pasta `~/tvbox` precisa ter `etc/apt/sources.list`, `etc/modprobe.d/blacklist-rk322x-box.conf` e, se usar `-w`, `etc/NetworkManager/system-connections/MinhaRede.nmconnection`.

**Imagem sem Wi-Fi (para compartilhar):**

```bash
sudo ./make_image.sh \
  -i Armbian_21.05.1_Rk322x-box_buster_legacy_4.4.194.img.xz \
  -t usuario@10.10.10.201 \
  -o Armbian_RK3228A_legacy_publica.img.xz
```

### Resultado

- `Armbian_RK3228A_legacy_custom.img.xz` (ou o nome dado em `-o`), com tamanho próximo ao da imagem oficial.
- `Armbian_RK3228A_legacy_custom.img.xz.sha256`.

O script mostra, ao final, um resumo do que ficou dentro da imagem (`armbianEnv.txt`, `sources.list`, blacklist e perfis Wi-Fi). Confira antes de gravar.

---

## `flash_sd.sh`

### O que ele faz

1. Confere a imagem (`xz -t` para `.xz` e SHA256, se informado).
2. Escolhe o dispositivo: o informado ou um da lista de candidatos (cartão SD, pendrive ou leitor `mmcblk`).
3. **Recusa** o disco do sistema, partições (como `/dev/sdb1`), discos que não parecem removíveis e cartões menores que a imagem.
4. Mostra o que será apagado e **pede que você digite o caminho do dispositivo** para confirmar.
5. Desmonta as partições, grava com `dd` e **lê o cartão de volta para comparar** com a imagem.
6. Com `-a`, copia um arquivo para a pasta `imagens` do cartão (uso com o Multitool).

### Opções

| Opção | Descrição |
| --- | --- |
| `IMAGEM` | Arquivo `.img` ou `.img.xz` a gravar. **Obrigatório.** |
| `DISPOSITIVO` | Ex.: `/dev/sdb` (disco inteiro, não `/dev/sdb1`). Se omitido, o script lista os candidatos. |
| `-s HASH` | SHA256 esperado do arquivo de imagem. |
| `-a ARQ` | Copia `ARQ` para a pasta `imagens` do cartão depois de gravar. |
| `-F` | Permite dispositivos que não parecem removíveis (nunca o disco do sistema). |
| `-h` | Mostra a ajuda. |

### Exemplos

**Gravar o Multitool no cartão (lista os candidatos e pergunta):**

```bash
sudo ./flash_sd.sh multitool.img
```

**Gravar o Multitool e já colocar a imagem personalizada na pasta `imagens`:**

```bash
sudo ./flash_sd.sh multitool.img /dev/sdb -a Armbian_RK3228A_legacy_custom.img.xz
```

**Testar o boot da imagem personalizada pelo cartão SD:**

```bash
sudo ./flash_sd.sh Armbian_RK3228A_legacy_custom.img.xz /dev/sdb
```

### Como descobrir o dispositivo certo

```bash
lsblk -o NAME,SIZE,MODEL,TRAN,RM,MOUNTPOINT
```

Procure pelo tamanho e pelo modelo do seu cartão. Na dúvida, rode o `lsblk` com o cartão **fora** e depois **dentro**, e veja qual dispositivo apareceu.

---

## Fluxo completo

```text
1. TV Box configurada (APT e Wi-Fi funcionando)
        ↓
2. make_image.sh  →  imagem personalizada (.img.xz + .sha256)
        ↓
3. flash_sd.sh imagem.img.xz /dev/sdX   →  teste de boot pelo cartão SD
        ↓
4. flash_sd.sh multitool.img /dev/sdX -a imagem.img.xz
        ↓
5. Multitool na TV Box  →  opção 5 (Burn Image to Flash)
```

1. Deixe uma TV Box com o APT e o Wi-Fi funcionando (guias de [APT](../apt_install/apt_armbian_rk322x.md) e [Wi-Fi](../wifi_settings/wifi_rk322x.md)).
2. Gere a imagem com o `make_image.sh`.
3. Grave a imagem personalizada em um cartão SD e dê boot pela TV Box para **testar antes de gravar na eMMC**. Verifique `ip link`, `nmcli device status` e `sudo apt update`.
4. Grave o Multitool no cartão (o mesmo ou outro) com o `flash_sd.sh`, usando `-a` para colocar a imagem na pasta `imagens`.
5. Dê boot pelo cartão e use a opção **5 (Burn Image to Flash)** do Multitool.

---

## Cuidados

- **Escolha do dispositivo:** o `flash_sd.sh` apaga todo o conteúdo do dispositivo. Confira o caminho antes de digitar a confirmação.
- **Senha do Wi-Fi:** com `-w`, a senha fica em texto dentro da imagem. Não publique essa imagem. Para compartilhar, gere sem `-w`.
- **Não versione os arquivos gerados:** `*.img`, `*.img.xz`, `*.tgz` e a pasta temporária `.make_image.*` não devem ir para o GitHub (veja o `.gitignore` do repositório).
- **Kernel:** o Wi-Fi depende do kernel 4.4.194. Depois do primeiro `apt upgrade`, bloqueie os pacotes de kernel (`apt-mark hold`), como descrito em [`iso_creating`](../iso_creating/iso_creating.md).
- **Outras placas:** as linhas `overlays` e `usbstoragequirks` valem para a placa usada no projeto. Em outra placa, ajuste as variáveis `OVERLAYS_LINE` e `USBQUIRKS_LINE`.

---

## Problemas comuns

| Mensagem | Causa e solução |
| --- | --- |
| `execute com sudo` | Os scripts exigem root. Rode com `sudo ./script.sh`. |
| `partição /dev/loopNp1 não apareceu` | O `losetup -P` não está criando as partições. Use Linux nativo ou WSL2 (em WSL1 e em alguns contêineres isso não funciona). |
| `pouco espaço em ...` | O `make_image.sh` precisa de cerca de 4 GB livres na pasta atual. Rode em outra pasta. |
| `o arquivo de saída já existe` | Apague o arquivo antigo ou use `-o` com outro nome. |
| `SHA256 da imagem base não confere` | Download corrompido ou hash digitado errado. Baixe de novo e recalcule com `sha256sum`. |
| `o sources.list não aponta para archive.debian.org` | O arquivo veio de uma TV Box sem o APT corrigido. Corrija o APT nela antes de gerar a imagem. |
| `... não parece removível` | O dispositivo não foi identificado como cartão ou pendrive. Se for realmente o cartão, use `-F`. |
| `... contém o sistema em uso` | Você apontou para o disco do computador. Escolha o dispositivo do cartão. |
| `a verificação falhou` | O cartão ou o leitor podem estar com defeito. Teste outro cartão ou outra porta USB. |
| `não achei a pasta 'imagens' no cartão` | O `-a` não encontrou a pasta. Monte o cartão e copie o arquivo manualmente. |
| O `ssh` pede senha várias vezes | Normal no modo `-t`: uma vez para o SSH (se não houver chave) e outra para o `sudo` da TV Box. |

