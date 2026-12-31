source "$(dirname "$0")/nodraft-ruby-examples.sh"
example proto 3.4.11 build app
(( failed == 0 )) || { echo "WRONG: an example failed"; exit 1; }
