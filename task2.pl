#!/usr/bin/perl
use strict;
use warnings;
use Data::Dumper;


my $top_cell = $ARGV[0];
die "Usage: $0 <cktname>\n" unless $top_cell;

sub rename_node {
    my ($node, $map, $prefix) = @_;
    return $node if $node =~ /^(vdd|vss|gnd)$/i;
    return $map->{$node} if exists $map->{$node};
    return "${prefix}${node}";
}

sub parse_circuit_file {
    my ($filename) = @_;
    my %subckts;
    my $name = '';
    my @buffer;

    open(my $fh, '<', $filename) or die "Cannot open $filename: $!\n";
    while (my $line = <$fh>) {
        chomp $line;
        next if $line =~ /^\s*$/ || $line =~ /^\*/;

        if ($line =~ /\.subckt\s+(\S+)/i) {
            $name = $1;
            @buffer = ($line);
        }
        elsif ($line =~ /\.ends/i) {
            push @buffer, $line;
            $subckts{$name} = [@buffer];
            $name = '';
        }
        elsif ($name) {
            push @buffer, $line;
        }
    }
    close $fh;
    return \%subckts;
}

sub flatten {
    my ($cell, $prefix, $map, $db, $params) = @_;
    my @flat;

    die "Subckt '$cell' not found\n" unless exists $db->{$cell};
    my @lines = @{ $db->{$cell} };
    my $decl = shift @lines;
    pop @lines;

    my @pins = split(/\s+/, $decl);
    shift @pins; shift @pins;
    @pins = grep { !/=/ } @pins;

    foreach my $line (@lines) {
        # Instance of another subckt
        if ($line =~ /^X(\S+)\s+(.*)$/i) {
            my ($inst, $rest) = ($1, $2);
            my @tokens = grep { $_ ne '' } split(/\s+/, $rest);
            my @extra;
            my $child_cell;

            while (@tokens && $tokens[-1] =~ /=/) {
                unshift @extra, pop @tokens;
            }
            $child_cell = pop @tokens if @tokens;

            unless (defined $child_cell && exists $db->{$child_cell}) {
                warn "Subckt $child_cell not found (instance $inst)\n";
                next;
            }

            my @nets = @tokens;
            my $child_decl = $db->{$child_cell}[0];
            my @child_pins = split(/\s+/, $child_decl);
            shift @child_pins; shift @child_pins;
            @child_pins = grep { !/=/ } @child_pins;

            die "Pin mismatch in $cell.$inst\n"
                unless @nets == @child_pins;

            my %child_map = %$map;
            for my $i (0 .. $#child_pins) {
                $child_map{$child_pins[$i]} = rename_node($nets[$i], $map, $prefix);
            }

            my %child_params = %{$params // {}};
            for my $param (@extra) {
                if ($param =~ /(\w+)=(\S+)/) {
                    my ($k, $v) = ($1, $2);
                    $v = $params->{$v} // $v if $v !~ /^[0-9.]+[a-z]?$/i;
                    $child_params{$k} = $v;
                }
            }

            my $child_prefix = "${prefix}x${inst}/";
            push @flat, flatten($child_cell, $child_prefix, \%child_map, $db, \%child_params);
        }
        # MOSFET
        elsif ($line =~ /^M(\S+)\s+(\S+\s+\S+\s+\S+\s+\S+)\s+(.*)$/i) {
            my ($name, $nodes, $tail) = ($1, $2, $3);
            my @n = map { rename_node($_, $map, $prefix) } split(/\s+/, $nodes);
            print Dumper(\$params);
            my $expr = $tail;
            for my $k (keys %{ $params // {} }) {
                my $v = $params->{$k};
                $expr =~ s/\b$k\b/$v/g;         # thay param rời rạc
                $expr =~ s/\bw=$k\b/w=$v/g;     # thay w=param
                $expr =~ s/\bl=$k\b/l=$v/g;     # thay l=param
            }

            push @flat, "M${prefix}m${name} @n $expr";
        }
        # Capacitor
        elsif ($line =~ /^C(\S+)\s+(\S+\s+\S+)\s+(\S+)$/i) {
            my ($name, $nodes, $val) = ($1, $2, $3);
            my @n = map { rename_node($_, $map, $prefix) } split(/\s+/, $nodes);
            push @flat, "C${prefix}c${name} @n $val";
        }
        # Resistor
        elsif ($line =~ /^R(\S+)\s+(\S+\s+\S+)\s+(\S+)$/i) {
            my ($name, $nodes, $val) = ($1, $2, $3);
            my @n = map { rename_node($_, $map, $prefix) } split(/\s+/, $nodes);
            push @flat, "R${prefix}r${name} @n $val";
        }
        # Current source
        elsif ($line =~ /^B(\S+)\s+(\S+\s+\S+)\s+(.*)$/i) {
            my ($name, $nodes, $expr) = ($1, $2, $3);
            my @n = map { rename_node($_, $map, $prefix) } split(/\s+/, $nodes);
            push @flat, "B${prefix}b${name} @n $expr";
        }
        else {
            push @flat, $line;
        }
    }
    return @flat;
}

sub write_flat {
    my ($filename, $flat, $db, $top) = @_;
    open(my $fh, '>', $filename) or die "Cannot open $filename: $!\n";
    my $decl = $db->{$top}[0];
    print $fh "$decl\n";
    print $fh join("\n", @$flat), "\n";
    print $fh ".ENDS\n";
    close $fh;
}

my $ckt = parse_circuit_file("$top_cell.ckt");
my %map;
my @flat = flatten($top_cell, '', \%map, $ckt, {});
write_flat("${top_cell}_flatten.ckt", \@flat, $ckt, $top_cell);
print "Flattened netlist: ${top_cell}_flatten.ckt\n";
