# Configuração de IP fixo do cluster (12 TV Box RK322x)

Como foi configurada a rede do cluster para que cada TV Box tenha sempre o mesmo IP: roteador próprio, reserva de DHCP por MAC, conexão ao Wi-Fi e testes.

## 1. Visão geral

- 12 TV Box RK322x com Armbian 21.05.1 (Buster, kernel 4.4.194-rk322x), nomeadas `tvbox01` a `tvbox12`.
- Rede própria do cluster, criada por um roteador TP-Link TL-WR841N (v9.3) **sem internet**, levado junto com o cluster.
- Cada box recebe o IP por **reserva de DHCP por MAC** feita no roteador. A box fica em DHCP automático e o roteador entrega sempre o mesmo IP para o mesmo MAC. Assim o IP não muda, independente de onde o cluster for ligado.

## 2. Plano de endereçamento

| Item | Valor |
|---|---|
| Rede | `10.10.10.0/24` |
| Roteador (gateway e painel) | `10.10.10.1` |
| Faixa DHCP dinâmica | `10.10.10.100` a `10.10.10.199` |
| Faixa reservada para as boxes | `10.10.10.201` a `10.10.10.212` |
| Wi-Fi | SSID `cluster-tcc`, 2,4 GHz |

A faixa das reservas (`.201` a `.212`) fica **fora** da faixa dinâmica, para evitar conflito com outros aparelhos.

| Box | Hostname | IP reservado | MAC (`wlan0`) |
|---|---|---|---|
| 01 | tvbox01 | 10.10.10.201 | 90:b5:7f:74:85:76 |

## 3. Configuração do roteador (TP-Link TL-WR841N)

### 3.1 Primeiro acesso

1. Ligar o roteador e esperar cerca de 2 minutos.
2. Se o Wi-Fi não aparecer, apertar **uma vez** o botão **WIFI ON/OFF** (lateral traseira, ao lado do WPS/RESET) e conferir se o LED do Wi-Fi acende.
3. Conectar o computador ao Wi-Fi do roteador (nome e senha na etiqueta de baixo; de fábrica o nome é `TP-LINK_` + final do MAC) ou por cabo em uma porta **LAN**.
4. Abrir `http://tplinklogin.net` (ou `http://192.168.0.1`). Login de fábrica: `admin` / `admin`.
5. Se necessário, restaurar o padrão de fábrica segurando **WPS/RESET** por cerca de 10 segundos com o roteador ligado.

Se o assistente "Passo a passo" aparecer pedindo o tipo de conexão WAN, escolher **IP Dinâmico**: o roteador não terá internet e a WAN não é usada.

### 3.2 Wi-Fi (menu Wireless)

**Wireless > Configurações Wireless**
- Habilitar rádio wireless e broadcast SSID.
- SSID: `cluster-tcc`; região: Brasil; modo: 11bgn misto.
- **Canal fixo** (1, 6 ou 11) e **largura de 20 MHz**. No modo automático o roteador pode escolher os canais 12/13, que o driver das RK322x não enxerga, e a rede não aparece nas boxes.

**Wireless > Segurança Wireless**
- WPA/WPA2 - Personal, com senha própria (não registrar a senha neste repositório).

### 3.3 DHCP

**DHCP > Configurações de DHCP**
- Servidor DHCP habilitado.
- Faixa: `10.10.10.100` a `10.10.10.199`.

### 3.4 Reserva de IP por MAC

**DHCP > Reserva de Endereços > Adicionar Novo**, uma vez para cada box:

| Campo | Valor |
|---|---|
| Endereço MAC | MAC da `wlan0` da box, no formato com hífen (ex.: `90-B5-7F-74-85-76`) |
| IP Reservado | IP da tabela da seção 2 (ex.: `10.10.10.201`) |
| Status | Habilitado |

Salvar. O item **Vincular IP & MAC** é outra função (filtro ARP) e **não** é usado.

### 3.5 IP da LAN do roteador (por último)

**Interfaces LAN/WAN > LAN**
- Endereço IP: `10.10.10.1`
- Máscara: `255.255.255.0`

Ao salvar, o roteador reinicia e o painel passa a abrir em `http://10.10.10.1`. Fazer esta etapa por último, para não perder o acesso no meio da configuração. Depois, conferir se a faixa do DHCP e as reservas ficaram na rede `10.10.10.x`.

## 4. Configuração de cada TV Box

### 4.1 Conectar ao Wi-Fi do cluster

Pelo menu de texto:

```bash
nmtui
```

Escolher **Activate a connection**, selecionar `rede-criada`, digitar a senha e confirmar.

Ou pela linha de comando:

```bash
nmcli device wifi rescan
nmcli device wifi list
nmcli device wifi connect "rede-criada" password "SENHA" ifname wlan0
```

Se a rede não aparecer na lista, conferir no roteador o canal fixo (1, 6 ou 11) e a largura de 20 MHz, e deixar a box a 1 ou 2 metros do roteador durante o teste.

### 4.2 Deixar o IP em modo automático

A reserva do roteador é quem entrega o IP, então a conexão da box **não** pode ter IP manual:

```bash
nmcli -f ipv4.method connection show rede-criada     # deve mostrar "auto"
```

Se mostrar `manual`:

```bash
nmcli connection modify cluster-tcc ipv4.method auto ipv4.addresses "" ipv4.gateway ""
nmcli connection up rede-criada
```

Conexões antigas com IP manual (por exemplo, de testes em outra rede) devem ser corrigidas ou apagadas com `nmcli connection delete "NOME"`.

### 4.3 Definir o hostname

```bash
sudo hostnamectl set-hostname tvbox01     # tvbox02, tvbox03, ...
```

### 4.4 Pegar o MAC

```bash
ip link show wlan0
```

O MAC é o valor depois de `link/ether` (seis pares separados por `:`). Anotar na tabela da seção 2 e cadastrar no roteador (seção 3.4), trocando `:` por `-`.

Os MACs das 12 boxes devem ser **diferentes** entre si. O driver Wi-Fi dessas TV Box às vezes repete ou muda o MAC; nesse caso a reserva não funciona e o MAC precisa ser fixado no Armbian.

## 5. Testes

### 5.1 Na própria box: o IP trocou?

Depois de cadastrar a reserva, renovar a conexão (ou reiniciar a box):

```bash
sudo nmcli device disconnect wlan0
sudo nmcli device connect wlan0
ip -4 addr show wlan0
```

O resultado esperado é o IP reservado, por exemplo `inet 10.10.10.201/24`. Se continuar com um IP da faixa dinâmica (`.100` a `.199`), reiniciar com `sudo reboot` e conferir de novo. Também conferir o gateway:

```bash
ip route | grep default       # esperado: via 10.10.10.1
```

### 5.2 O MAC é estável?

Reiniciar a box e comparar:

```bash
ip link show wlan0
```

O MAC deve ser o mesmo de antes do reinício. Se mudou, a reserva por MAC não é confiável para essa box.

### 5.3 Do computador: a box responde?

Com o computador conectado ao `cluster-tcc`:

```bash
ping -c 3 10.10.10.201
```

### 5.4 Testar as 12 de uma vez

```bash
for i in $(seq 1 12); do
  ip="10.10.10.$((200+i))"
  ping -c1 -W1 $ip >/dev/null && echo "tvbox$(printf %02d $i) ($ip) ok" || echo "tvbox$(printf %02d $i) ($ip) FALHOU"
done
```

No roteador, a lista de clientes DHCP (**DHCP > Lista de Clientes DHCP**) também mostra o IP e o MAC de cada box conectada, e serve para conferir se cada MAC recebeu o IP reservado.

## 6. Observações

- Ligar as 12 ao mesmo tempo pode derrubar fontes fracas ou réguas sobrecarregadas; se alguma não subir, ligar em grupos.
- O TL-WR841N tem Wi-Fi só em 2,4 GHz (300 Mbps). Com as 12 boxes no mesmo Wi-Fi, a latência e a vazão podem variar, o que deve ser considerado nos benchmarks do TCC.
- Como o roteador não tem internet, qualquer pacote ou atualização precisa ser instalado nas boxes **antes** de levá-las para essa rede.