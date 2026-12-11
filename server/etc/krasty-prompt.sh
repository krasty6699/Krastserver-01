# ES: Prompt del servidor: [SERVER] en rojo para el usuario, franja ROOT blanca sobre rojo para root. Imposible confundir la máquina.
# EN: Server prompt: red [SERVER] for the user, white-on-red ROOT band for root. Impossible to mistake the machine.
# IT: Prompt del server: [SERVER] in rosso per l'utente, fascia ROOT bianca su rosso per root. Impossibile sbagliare macchina.
# ----------------------------------------------------------------------
# /etc/krasty-prompt.sh — prompt riconoscibile su krastserver-01
# Caricato dall'ultima riga di ~/.bashrc (krasty e root). Rimozione: togliere quella riga.
case $- in *i*) ;; *) return 0 ;; esac
if [ "$(id -u)" -eq 0 ]; then
  # root: fascia bianca su ROSSO + a capo, impossibile non notarla
  PS1='\[\e[1;97;41m\] ROOT @ \h \[\e[0m\] \[\e[1;34m\]\w\[\e[0m\]\n\[\e[1;31m\]#\[\e[0m\] '
else
  PS1='\[\e[1;31m\][SERVER] \u@\h\[\e[0m\]:\[\e[1;34m\]\w\[\e[0m\]\$ '
fi
# titolo della scheda di Konsole
PS1="\[\e]0;SERVER \u@\h: \w\a\]$PS1"
