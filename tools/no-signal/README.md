# no-signal: an app in a simulator, without its signal

A simulator uses the Mac's connection and has no airplane mode, so saving and opening an app offline could only be tried on a phone. This puts a small library into a **copy** of the app, in that simulator only. While the signal is off, every request the app makes fails the way it does on a phone with none (`NSURLErrorNotConnectedToInternet`).

```bash
T=ripul-ios-sdk/tools/no-signal/no-signal.sh
$T install <udid> build/…/Some.app     # puts the copy in the simulator, over the same app and its data
$T open <udid> com.example.app         # opens it with its signal ("off" at the end: without)
$T off <udid>                          # the signal goes
$T log <udid>                          # which requests were refused
$T on <udid>                           # and comes back
```

Works for a simulator borrowed from another Mac too.

- **The system isn't told.** `NWPathMonitor` goes on saying the phone is connected. That is the hard case, and a common one: a weak signal, or a server that is away for a moment. For the easy case (airplane mode) use a phone.
- **What the app answers itself is left alone:** its own `URLProtocol` classes come first, then this, then the system's.
- **Only by hand.** It is not in any target, and never goes into a build.
- Install the ordinary app again when you have finished.
