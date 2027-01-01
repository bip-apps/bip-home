# Bip Box first boot: pre-enrolled appliance development lifecycle

The generic VM stages the service unit and source only; neither is enabled or
installed as a system service. The generic USB development installer likewise
contains no user identity and never rewrites a disk automatically. No current
Bip Home, Linux server, or existing personal data should be altered.

A future trusted manufacturing or explicit DIY preparation step must configure
a dedicated unprivileged bipbox account; place only that unit's generated
device/ folder (not private-owner-label/) in a private mode-0700 directory at
/var/lib/bip-box owned by bipbox; privately supply the matching QR to its owner;
install the vetted source and distribution DNS-SD dependency; explicitly
authorize one window as that unprivileged local account with first_boot.py
arm --confirm-local; and enable the separately reviewed systemd unit only on
that dedicated QA appliance. These operations are not performed by this
milestone.

At boot, the unit runs only if an arm marker and device state exist. It waits
up to 120 seconds for an unambiguous device-backed private Ethernet interface
and leaves the marker untouched if no such network is available. An ambiguous
network requires local configuration rather than guessing. Once the listener
has bound successfully, but before discovery or accepting credentials, the
arm file is atomically renamed to a spent marker and durably synchronized.
Competing starts cannot consume the same arm twice. The listener advertises
for one ten-minute activation window and then stops; reboot never recreates a
consumed token. A claimed device cannot be rearmed. If power fails after
consumption but before claiming, only explicitly authorized local rearming
is allowed. No password, reset API, shell or root installation endpoint is
exposed. The generic image cannot automatically activate.

Recovery after loss of the owner's phone, physical rearm mechanism, actual
first-boot unit installation and VM/hardware activation, owner-authorized
service installation and signed release verification are still separate
acceptance gates. This code does not claim to have tested the actual service
unit at physical boot.
