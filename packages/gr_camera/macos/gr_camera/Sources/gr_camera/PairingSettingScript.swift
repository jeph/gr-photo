/// The program `RootStep` runs as root for the pairing setting
/// (research/macos-desktop.md §1 and §3), in zsh, which can take on root's
/// identity in full.
///
/// Its first argument is what to do: `pair` turns the setting on, waits and
/// puts it back; `remove` puts back what an earlier `pair` left on. The
/// second one, there with `remove` and for a `pair` that finds the setting
/// left on, is the value to put back, empty for none. It prints a line for
/// each thing that happened: `PlatformPairingSetting` in Dart reads `on`,
/// `inUse`, `notInEffect`, `restored` and `notRestored`, and the others are
/// for the log.
enum PairingSettingScript {
  /// The script holds a lock on this file for as long as it runs, so that
  /// two copies of the app, or two users, never change the setting under each
  /// other. Only root can write in the folder, and it is empty after a start
  /// of the Mac.
  static let lock = "/var/run/io.jeph.grphoto.pairing-setting"

  static let text = """
    lock=\(lock)

    """ + #"""
    zmodload zsh/system
    # Tells the app. Not with `print`: it keeps what it could not write to an
    # app that has gone, and the script then fails before it has put the
    # setting back.
    say() {
      syswrite "$1"$'\n'
    }

    say "pid $$"
    # With root as the real user too, only root can signal this process.
    UID=0
    # The app may be gone when the setting is put back.
    trap '' PIPE
    trap 'stopped=1' HUP INT TERM
    exec 2>&1

    domain=/Library/Preferences/com.apple.MobileBluetooth.debug
    key=OverrideInitiatorKeys
    # Seconds to wait for the app to finish.
    limit=600

    # Prints the key's value, or nothing when it has none; fails when the
    # settings can't be read. Through `defaults`, so that cfprefsd, which
    # bluetoothd asks, knows.
    value() {
      local settings found
      settings=$(defaults export $domain -) &&
        print -r -- $settings | plutil -lint -s - || return 1
      found=$(print -r -- $settings | plutil -extract LE.$key raw -o - - 2>/dev/null) &&
        print -r -- $found
      return 0
    }

    # Sets the key, or without a value removes it. Other keys stay.
    put() {
      if [[ -n $1 ]]; then
        defaults write $domain LE -dict-add $key -int $1
      elif [[ $(defaults export $domain - | plutil -extract LE raw -o - -) == $key ]]; then
        defaults delete $domain LE
      else
        local rest
        rest=$(defaults export $domain - |
          plutil -extract LE xml1 -o - - | plutil -remove $key -o - -)
        [[ -n $rest ]] && defaults write $domain LE $rest
      fi
    }

    restart() {
      local old=$(pgrep -n -x -U 0 bluetoothd)
      since=$(date '+%Y-%m-%d %H:%M:%S')
      [[ -n $old ]] && kill $old
      # launchd holds it back for up to 10 s when it had only just started.
      repeat 75; do
        running=$(pgrep -n -x -U 0 bluetoothd)
        if [[ -n $running && $running != $old ]]; then
          say "bluetoothd $running"
          return 0
        fi
        sleep 0.2
      done
      say "bluetoothd did not start again"
      return 1
    }

    # bluetoothd logs the value once it has started its radio with it.
    # A `log` that is stuck is ended: it must not hold the setting on, nor
    # run as root after this script. It gets nothing of the app's socket,
    # whose end tells the app that this script is over.
    confirmed() {
      local deadline=$((SECONDS + 20)) shown text piece code
      while ((SECONDS < deadline)); do
        exec {shown}< <(exec /usr/bin/log show --style compact --start $since --predicate \
          "processID == $running AND eventMessage CONTAINS 'Overriding initiator keys'" \
          </dev/null 2>/dev/null)
        text=
        while true; do
          sysread -t $((deadline > SECONDS ? deadline - SECONDS : 1)) -i $shown piece
          code=$?
          ((code == 0)) || break
          text+=$piece
        done
        # Status 4 is the limit; after any other, `log` has ended by itself.
        ((code == 4)) && kill -9 ${sysparams[procsubstpid]}
        exec {shown}<&-
        [[ $text == *'initiator keys to 0x1'$'\n'* ]] && return 0
        sleep 0.5
      done
      return 1
    }

    # `restored` only when the setting could be read and is as it was.
    restore() {
      local now
      now=$(value) && [[ $now == 1 ]] && put $before
      if ! now=$(value) || [[ $now == 1 && $before != 1 ]] || ! restart; then
        say notRestored
      else
        say restored
      fi
    }

    # The lock ends with this process, however that happens, and none that it
    # starts takes part in it.
    umask 022
    : >>$lock
    if ! zsystem flock -t 0 $lock; then
      say inUse
      exit
    fi

    if [[ $1 == remove ]]; then
      before=$2
      restore
      exit
    fi

    if ! before=$(value) || [[ -n $before && $before != <0-255> ]]; then
      say "unexpected value ${before:-that could not be read}"
      say notInEffect
      say restored
      exit
    fi
    (($# > 1)) && [[ $before == 1 ]] && before=$2
    say "before ${before:-none}"
    put 1
    if restart && confirmed; then
      say on
      end=$((SECONDS + limit))
      # Status 4 is a second without anything from the app. Everything else
      # ends the wait: its word to finish, or its end, however it came.
      until ((stopped || SECONDS >= end)); do
        sysread -t 1 -s 1 word
        (($? == 4)) || break
      done
    else
      say notInEffect
    fi
    restore
    """#
}
