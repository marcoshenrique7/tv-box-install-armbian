import os, re, subprocess, threading
from concurrent.futures import ThreadPoolExecutor
from flask import Flask, jsonify, send_from_directory

# ============ CONFIGURE AQUI ============
# (nome, IP) de cada TV Box. tvbox01 = 10.10.10.201 ... tvbox20 = 10.10.10.220. Ajuste se for diferente.
HOSTS = [(f"tvbox{i:02d}", f"10.10.10.{200 + i}") for i in range(1, 21)]
# Usuário SSH de cada box (você disse que é igual ao hostname)
def usuario(nome):
    return nome

# Caminho da chave privada SSH. Deixe None para usar a chave padrão
# (~/.ssh/id_ed25519 ou ~/.ssh/id_rsa). Exemplo: CHAVE = "C:/Users/voce/.ssh/tvbox"
CHAVE = None
# ========================================

app = Flask(__name__)
anterior = {}  # última leitura de /proc/stat por box, para calcular % de CPU
trava = threading.Lock()  # evita duas coletas ao mesmo tempo

CMD = ("head -1 /proc/stat; grep -E 'MemTotal|MemAvailable' /proc/meminfo; "
       "cat /sys/class/thermal/thermal_zone0/temp 2>/dev/null; cut -d' ' -f1 /proc/uptime")


def ping(ip):
    flags = ["-n", "1", "-w", "1000"] if os.name == "nt" else ["-c", "1", "-W", "1"]
    p = subprocess.run(["ping", *flags, ip], capture_output=True, text=True, errors="ignore")
    # No Windows, "host inacessível" também retorna código 0; por isso exige TTL na resposta
    return p.returncode == 0 and "TTL=" in p.stdout.upper()


def coletar(host):
    nome, ip = host
    r = {"nome": nome, "ip": ip, "ligada": False, "ssh": False}
    if not ping(ip):
        anterior.pop(nome, None)
        return r
    r["ligada"] = True
    try:
        cmd = ["ssh", "-o", "BatchMode=yes", "-o", "ConnectTimeout=4",
               "-o", "StrictHostKeyChecking=accept-new"]
        if CHAVE:
            cmd += ["-i", CHAVE]
        cmd += [f"{usuario(nome)}@{ip}", CMD]
        p = subprocess.run(cmd, capture_output=True, text=True, errors="ignore", timeout=8)
        linhas = p.stdout.strip().split("\n")
        if p.returncode != 0 or not linhas[0].startswith("cpu"):
            return r
        n = list(map(int, linhas[0].split()[1:]))
        idle, total = n[3] + n[4], sum(n[:8])
        if nome in anterior:
            di, dt = idle - anterior[nome][0], total - anterior[nome][1]
            r["cpu"] = round(100 * (1 - di / dt), 1) if dt > 0 else 0
        anterior[nome] = (idle, total)
        mem = {}
        for l in linhas[1:]:
            if l.startswith("Mem"):
                mem[l.split(":")[0]] = int(re.findall(r"\d+", l)[0])
            elif re.fullmatch(r"\d+", l):
                r["temp"] = int(l) / 1000
            elif re.fullmatch(r"\d+\.\d+", l):
                r["uptime"] = int(float(l))
        r["ram_total"] = mem["MemTotal"] // 1024
        r["ram_usada"] = (mem["MemTotal"] - mem["MemAvailable"]) // 1024
        r["ssh"] = True
    except Exception:
        pass
    return r


@app.route("/api/status")
def status():
    with trava, ThreadPoolExecutor(len(HOSTS)) as ex:
        return jsonify(list(ex.map(coletar, HOSTS)))


@app.route("/")
def index():
    return send_from_directory(os.path.dirname(os.path.abspath(__file__)), "index.html")


if __name__ == "__main__":
    app.run(port=8000)
