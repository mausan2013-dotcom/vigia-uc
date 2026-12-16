#!/usr/bin/env bash
# Vigia de disponibilidade: site + /api/saude + validade do certificado. Avisa por push (ntfy).
# O estado fica em $DIR e é commitado pelo workflow, porque o runner não guarda nada entre execuções.
set -u
URL="${URL:-https://uniquecar.com.br}"
DIR="${DIR:-estado}"
PREFIXO="${PREFIXO:-}"
: "${NTFY_TOPIC:?falta o segredo NTFY_TOPIC}"
mkdir -p "$DIR"
agora=$(date +%s)

avisar() { # titulo, texto, prioridade (1-5). Se o push falhar, a execução falha e o GitHub manda e-mail.
  jq -n --arg t "$NTFY_TOPIC" --arg ti "$PREFIXO$1" --arg m "$2" --argjson p "$3" \
     '{topic:$t, title:$ti, message:$m, priority:$p}' |
    curl -fsS -m 20 --retry 3 -o /dev/null -H 'Content-Type: application/json' --data-binary @- https://ntfy.sh ||
    { echo "falha ao enviar o push"; exit 1; }
}
vencido() { # arquivo, segundos desde o último aviso
  [ $((agora - $(cat "$DIR/$1" 2>/dev/null || echo 0))) -ge "$2" ]
}

saude() { [ "$(curl -s -m 15 "$URL/api/saude")" = "ok" ]; }
home()  { [ "$(curl -s -m 15 -o /dev/null -w '%{http_code}' "$URL/")" = "200" ]; }
if { saude && home; } || { sleep 20; saude && home; }; then
  echo "no ar"
  if [ -f "$DIR/fora" ]; then
    min=$(( (agora - $(cat "$DIR/fora")) / 60 ))
    avisar "Site Unique voltou" "No ar de novo, depois de cerca de $min min." 3
    rm -f "$DIR/fora" "$DIR/aviso-fora"
  fi
else
  echo "fora do ar"
  [ -f "$DIR/fora" ] || echo "$agora" > "$DIR/fora"
  if vencido aviso-fora 3600; then
    avisar "Site Unique FORA DO AR" "$URL não responde. Veja: fly status -a unique-sistema" 5
    echo "$agora" > "$DIR/aviso-fora"
  fi
fi

case "$URL" in
  https://*)
    host=${URL#https://}; host=${host%%/*}
    fim=$(echo | timeout 20 openssl s_client -servername "$host" -connect "$host:443" 2>/dev/null | openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2)
    if [ -n "$fim" ]; then
      dias=$(( ($(date -d "$fim" +%s) - agora) / 86400 ))
      echo "certificado: $dias dias"
      if [ "$dias" -lt 14 ] && vencido aviso-cert 86400; then
        avisar "Site Unique: certificado" "O certificado HTTPS vence em $dias dias. Veja: fly certs show $host" 4
        echo "$agora" > "$DIR/aviso-cert"
      fi
    fi ;;
esac
exit 0
