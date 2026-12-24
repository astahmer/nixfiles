# ssh asks this before a command to a shared host: `ssh-share.pl HOST` from a `Match exec` in ~/.ssh/config. Exit 0: use the
# connection HOST-1. Exit 1 with the file pick/<pid of ssh>-<N>: use HOST-N. Exit 1 without one: connect as if nothing were shared.
# SSH_SHARE_CONFIG names the config of a test. The last is the answer to every doubt, so a fault in here costs the time of a new connection and never a command.
use strict; use warnings; use Fcntl qw(:flock); use IO::Select; use POSIX ();
my $connections = 8;     # to one host at most
my $clients = 4;         # on one connection; a server takes 10 sessions on it (MaxSessions), and says so loudly when asked for more
my $sessions = 7;        # that the server may count on it, this look included: a killed client's command keeps its session
my $answer = 3;          # seconds an open connection may take to answer, before the next command gets another one
my $host = shift // ''; my $config = $ENV{SSH_SHARE_CONFIG} // '';
exit 1 if ($ENV{SSH_SHARE} // '') eq 'off' || $host !~ /^[A-Za-z0-9][A-Za-z0-9.-]*$/;
my $dir = $ENV{SSH_SHARE_DIR} // "$ENV{HOME}/.ssh/share"; my $me = getppid; my $wait = 5;
exit 1 unless plain($me);
umask 077; mkdir $dir; mkdir "$dir/pick"; chdir $dir or exit 1;
open STDIN, '<', '/dev/null'; open STDOUT, '>', '/dev/null'; open STDERR, '>', '/dev/null';
unlink grep { m{/(\d+)-\d+$} && ($1 == $me || !kill 0, $1) } glob 'pick/*';
exit 1 if -e "$host.down" && time - (stat _)[9] < 10;
for my $n (1 .. $connections) {
  my $name = "$host-$n"; my $lease = lease($name) or next;
  if (usable($name)) { exit 0 if $n == 1; open my $f, '>', "pick/$me-$n"; exit 1 }
  unlink $lease; last if -e "$host.down";
}
exit 1;

# A command or a file copy with nothing but harmless options. A tunnel, a terminal, another user, key or port: not shared.
sub plain {
  my @words = words($_[0]); return 0 unless @words && (shift @words) =~ m{(^|/)ssh$};
  my ($named, $subsystem) = (0, 0);
  while (@words) {
    my $word = shift @words;
    if ($word eq '--') { next }
    if ($word eq '-F') { return 0 unless $config ne '' && (shift(@words) // '') eq $config; next }
    if ($word =~ /^-o(.*)/) {
      my $option = $1 ne '' ? $1 : shift(@words) // return 0; my ($key, $value) = split /=/, lc $option, 2;
      $wait = $value if $key eq 'connecttimeout' && ($value // '') =~ /^\d+$/ && $value < $wait && $value > 0;
      return 0 unless $key =~ /^(batchmode|connecttimeout|connectionattempts|loglevel|stricthostkeychecking|serveralive(interval|countmax)|passwordauthentication|kbdinteractiveauthentication|numberofpasswordprompts|permitlocalcommand|clearallforwardings)$/
        || $option =~ /^(RemoteCommand=none|RequestTTY=no|ForwardAgent=no|ForwardX11=no)$/i;
    } elsif ($word =~ /^-[Tqn46Caxs]+$/) { $subsystem = 1 if $word =~ /s/ }
    elsif ($word =~ /^-/) { return 0 }
    elsif (!$named) { return 0 unless $word eq $host; $named = 1 }
    else { return 1 }
  }
  return 0;
}
sub words {
  if (open my $f, '<', "/proc/$_[0]/cmdline") { local $/; return split /\0/, <$f> // '' }
  open my $f, '-|', '/bin/ps', '-ww', '-o', 'args=', '-p', $_[0] or return; local $/; return split ' ', <$f> // '';
}
sub locked { open my $f, '>>', $_[0] or return; flock $f, LOCK_EX or return; $f }
# A place on the connection, held as long as the ssh that asked lives.
sub lease {
  my $name = shift; my $lock = locked("$name.places") or return; mkdir "$name.d"; my @held;
  for (glob "$name.d/*") { m{(\d+)$} && kill(0, $1) ? push @held, $1 : unlink $_ }
  # A number that came round belongs to another program now.
  if (@held >= $clients) { @held = grep { ((words($_))[0] // '') =~ m{(^|/)ssh$} ? 1 : (unlink("$name.d/$_"), 0)[1] } @held }
  return if @held >= $clients; open my $f, '>', "$name.d/$me" or return; "$name.d/$me";
}
sub usable {
  my $name = shift;
  for (1 .. 2) {
    my $socket = readlink $name;
    if (!defined $socket || !-S $socket) { $socket = start($name) // return 0 }
    my ($said, $late) = run($answer, 'ssh', '-F', '/dev/null', '-S', $socket, '-o', 'ProxyCommand=false', '-o', 'BatchMode=yes', $host,
      'if read -r a 2>/dev/null </proc/$PPID/task/$PPID/children; then set -- $a; echo n$#; else ps -axo ppid= | awk -v p=$PPID \'$1==p{n++} END{print "n" n}\'; fi');
    return $1 <= $sessions if $said =~ /^n\s*(\d+)$/m;
    # One that is full is kept.
    return 0 if !$late && answers($socket);
    # Only set aside: what runs on it goes on, and the connection ends when that has.
    my $lock = locked("$name.start") or return 0;
    unlink $name if (readlink($name) // '') eq $socket;
  }
  0;
}
sub answers { my ($said, $late, $code) = run(1, 'ssh', '-F', '/dev/null', '-S', $_[0], '-O', 'check', $host); !$late && $code == 0 }
# One of the callers that find no connection opens it, the others wait for it.
sub start {
  my $name = shift; my $lock = locked("$name.start") or return; my $socket = readlink $name;
  return $socket if defined $socket && -S $socket;
  return if -e "$host.down" && time - (stat _)[9] < 10;
  $socket = "$name.$$"; local $ENV{SSH_SHARE} = 'off';
  my (undef, $late, $code) = run($wait + 5, 'ssh', ($config ne '' ? ('-F', $config) : ()), '-o', 'BatchMode=yes', '-o', "ConnectTimeout=$wait",
    '-M', '-S', "$dir/$socket", '-o', 'ControlPersist=10m', '-f', '-N', $host);
  if ($late || $code || !-S $socket) { open my $f, '>', "$host.down"; utime undef, undef, "$host.down"; return }
  unlink "$host.down", $name; symlink $socket, $name; $socket;
}
# The output of a program, whether it was ended at its limit, and its exit code.
sub run {
  my ($limit, @program) = @_; pipe my $out, my $in or return ('', 0, 1); my $child = fork // return ('', 0, 1);
  if (!$child) { open STDOUT, '>&', $in; close $out; { exec @program } POSIX::_exit(127) }
  close $in; my ($said, $end, $select) = ('', time + $limit, IO::Select->new($out));
  while (1) {
    if (!$select->can_read(0.1)) { next if time <= $end; kill 'KILL', $child; waitpid $child, 0; return ($said, 1, 1) }
    sysread($out, $said, 4096, length $said) or last;
  }
  waitpid $child, 0; ($said, 0, $? >> 8);
}
