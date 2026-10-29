# usage: ethsnap.sh <iface>  -> nonzero-able drop/discard/error/pause/xoff counters
sudo ethtool -S "$1" | grep -i -E 'drop|discard|err|pause|xoff|xon|fcs|crc|oversize|undersize|jabber|fragment|busy|full|dcb|prio' | sed 's/^ *//'
