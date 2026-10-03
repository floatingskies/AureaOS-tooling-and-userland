#!/usr/bin/env perl
# Apply v2/ci/insert-shims.txt: fixes that must add code, not rewrite a line.
#
#   v2/ci/apply-insert-shims.pl <spec-file> <tree-root>
#
# Spec format, groups separated by a line of exactly "---":
#
#   <path-glob>
#   <<<INSERT
#   ...block...
#   >>>
#   <the existing line to insert immediately before>
#   ---
#
# Both halves are explicit. An earlier revision inferred the anchor from the
# block and got it wrong three separate times -- anchoring on the block's first
# line, then on its first non-comment line -- and in every case the anchor was
# part of the code being *inserted*, so it did not exist in the target file and
# the insertion silently did nothing. Each miss printed "anchor not found,
# skipping" and left a one-line rewrite referencing an undefined constant, which
# would have surfaced as a Rust compile error rather than a shim error.
use strict;
use warnings;

my ($spec_file, $root) = @ARGV;
die "usage: $0 <spec-file> <tree-root>\n" unless $spec_file && $root;
die "$spec_file: missing\n" unless -f $spec_file;

open my $fh, '<', $spec_file or die "$spec_file: $!\n";
my @raw = <$fh>;
close $fh;

# ---- parse -----------------------------------------------------------------
my @rules;
my ($path, @block, $anchor, $in_insert);
for my $line (@raw) {
    chomp $line;
    if ($line eq '---') {
        if (defined $path && @block && defined $anchor) {
            push @rules, {
                path   => $path,
                block  => join("\n", @block) . "\n",
                anchor => $anchor,
            };
        } elsif (defined $path) {
            die "$spec_file: group for '$path' is missing a <<<INSERT block or an anchor line\n";
        }
        undef $path; @block = (); undef $anchor; $in_insert = 0;
        next;
    }
    if ($line =~ /^<<<INSERT$/) { $in_insert = 1; next }
    if ($line =~ /^>>>$/)       { $in_insert = 0; next }
    # Comment lines are documentation. They are skipped wherever they appear
    # outside an <<<INSERT block.
    #
    # This check has to come first and be unconditional: a trailing comment
    # paragraph after the last "---" was otherwise being read as the next
    # group's path, and the applier then went looking for a file called
    # "# Symptom this fixes..." in every tree.
    # Skip blank lines and comments alike. Blank lines matter: the spec has one
    # between the header block and the first path, and `if (!defined $path)`
    # then took that empty string as the path -- so the applier went looking for
    # a file named "" in every tree, matched everything, and reported the first
    # file it touched (release.sh) as having a missing anchor. The visible
    # symptom pointed at release.sh, which is nowhere near the real problem.
    next if $line =~ /^\s*$/;
    next if $line =~ /^\s*#/;

    if (!defined $path) {
        $path = $line;
        next;
    }
    if ($in_insert) {
        push @block, $line;
    } elsif (!defined $anchor && $line =~ /\S/) {
        $anchor = $line;
    }
}
die "$spec_file: no active rules\n" unless @rules;

# ---- apply -----------------------------------------------------------------
# Collect the candidate files once; the tree is walked per rule otherwise.
my @all_files;
my @stack = ($root);
while (my $dir = shift @stack) {
    opendir my $dh, $dir or next;
    my @e = grep { $_ ne '.' && $_ ne '..' } readdir $dh;
    closedir $dh;
    for my $f (@e) {
        next if $f =~ /^(\.git|target|\.cargo)$/;
        my $abs = "$dir/$f";
        next if -l $abs;
        if (-d $abs) { push @stack, $abs; next }
        push @all_files, $abs;
    }
}

sub rel_matches {
    my ($abs, $pattern) = @_;
    my $a = $abs;
    $a =~ s{^\Q$root\E/}{};
    my @w = split m{/}, $pattern;
    my @h = split m{/}, $a;
    return 0 if @h < @w;
    return join('/', @h[ -@w .. -1 ]) eq join('/', @w);
}

my $applied = 0;
for my $r (@rules) {
    my @match = grep { rel_matches($_, $r->{path}) } @all_files;

    unless (@match) {
        # Not an error: most packages simply do not contain this file, and the
        # pika-device-manager case is deliberate -- its upstream is already
        # fixed, so the rule must not match it.
        print STDERR "insert-shims: no file matches '$r->{path}' (already correct upstream?)\n";
        next;
    }

    for my $file (@match) {
        open my $in, '<', $file or die "$file: $!\n";
        my @lines = <$in>;
        close $in;

        # Idempotent: if the block is already there verbatim, do nothing. A
        # re-run must not produce a second copy of the constant.
        my $text = join '', @lines;
        if (index($text, $r->{block}) >= 0) {
            print STDERR "insert-shims: $file: block already present, skipping\n";
            next;
        }

        my $target;
        for my $i (0 .. $#lines) {
            next unless $lines[$i] =~ /^\Q$r->{anchor}\E/;
            $target = $i;
            last;
        }
        if (!defined $target) {
            # Not fatal. A rule is scoped to one package but the applier walks
            # the whole tree, so an unrelated src/build_ui/mod.rs -- pika-drivers
            # has one, pika-device-manager does not -- legitimately fails to find
            # the anchor. Dying there would make one package's fix block another
            # package's build.
            #
            # The first version did die, which meant the pika-device-manager
            # cfhdb fix could not be applied to pika-drivers at all. Reported as
            # a skip with the reason, so a genuinely stale anchor is still
            # visible rather than silently ignored.
            print STDERR "insert-shims: $file: anchor not found (rule is for another package?): '$r->{anchor}'\n";
            next;
        }

        splice @lines, $target, 0, $r->{block};
        open my $out, '>', $file or die "$file: $!\n";
        print $out @lines;
        close $out;
        $applied++;
        print STDERR "insert-shims: $file: inserted block before line " . ($target + 1) . "\n";
    }
}

print STDERR "insert-shims: applied $applied insertion(s)\n";
exit 0;