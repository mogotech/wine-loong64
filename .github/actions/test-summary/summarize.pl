#!/usr/bin/perl
# Summarize winetest JUnit XML reports in the GitHub Actions job summary and
# annotate the failing tests.
#
# Usage: summarize.pl REPORT_GLOB...
#
# Each argument is a glob pattern matching the directories that contain the
# winetest.xml report of a test run, as written by "winetest -J". The directory
# name is used to label the report.

use strict;
use warnings;

my $max_rows = 100;        # failing tests listed in the summary, per run
my $max_annotations = 9;   # GitHub only displays 10 error annotations per step
my $max_message = 400;     # longest failing test message used for an annotation

# Undo the escaping done by winetest's xmlescape().

sub unescape($)
{
  my $str = shift;

  $str =~ s/&lt;/</g;
  $str =~ s/&gt;/>/g;
  $str =~ s/&quot;/"/g;
  $str =~ s/&amp;/&/g;
  return $str;
}

# Escape text for use inside a Markdown table cell.

sub markdown($)
{
  my $str = shift;

  $str =~ s/`/'/g;
  $str =~ s/\|/\\|/g;
  $str =~ s/\r?\n/ /g;
  return $str;
}

# Escape text for use in a workflow command, in its data or in a property value.

sub command($;$)
{
  my ($str, $property) = @_;

  $str =~ s/%/%25/g;
  $str =~ s/\r/%0D/g;
  $str =~ s/\n/%0A/g;
  if ($property)
  {
    $str =~ s/:/%3A/g;
    $str =~ s/,/%2C/g;
  }
  return $str;
}

# Parse a report, or return undef if it doesn't exist.

sub parse_report($)
{
  my ($dir) = @_;
  my %report = (label => $dir, tests => 0, failures => 0, skipped => 0,
                failed => [], failed_count => 0, complete => 0);
  my $file = "$dir/winetest.xml";
  my ($fh, $line);

  return undef unless open($fh, "<", $file);
  $report{label} =~ s{.*/}{};
  $report{label} =~ s/^winetest-results-//;
  while (defined($line = <$fh>))
  {
    if ($line =~ /<testsuite\b[^>]*\btests="(\d+)"[^>]*\bfailures="(\d+)"[^>]*\bskipped="(\d+)"/)
    {
      $report{tests} += $1;
      $report{failures} += $2;
      $report{skipped} += $3;
    }
    elsif ($line =~ /<testcase\b[^>]*\bname="([^"]*)"[^>]*\bfile="([^"]*)"[^>]*>.*<failure\/>/)
    {
      $report{failed_count}++;
      push @{$report{failed}}, [unescape($1), unescape($2)] if @{$report{failed}} < $max_rows;
    }
    $report{complete} = 1 if $line =~ m{</testsuites\s*>|<\s*testsuites\s*/>};
  }
  close($fh);
  return \%report;
}

# Expand the patterns ourselves, so that they also work when quoted.
my @dirs = map { my @matches = glob($_); @matches ? @matches : $_ } @ARGV;
my @reports = grep { defined } map { parse_report($_) } @dirs;
my $summary = "";

if (!@reports)
{
  $summary .= "No winetest reports were produced.\n";
}
else
{
  my %total = (tests => 0, failures => 0, skipped => 0);
  my @failed;

  foreach my $report (@reports)
  {
    $total{$_} += $report->{$_} foreach qw(tests failures skipped);
    push @failed, map { [$report->{label}, @$_] } @{$report->{failed}};
  }

  $summary .= "## Wine tests\n\n";
  $summary .= "| Run | Tests | Failures | Skipped |\n| --- | ---: | ---: | ---: |\n";
  foreach my $report (@reports)
  {
    my $label = $report->{label};

    $label .= " (incomplete)" unless $report->{complete};
    $summary .= sprintf("| %s | %d | %d | %d |\n", markdown($label), @{$report}{qw(tests failures skipped)});
  }
  $summary .= sprintf("| **Total** | %d | %d | %d |\n", @total{qw(tests failures skipped)});

  if (@failed)
  {
    my $count = 0;
    my $shown = 0;

    $count += $_->{failed_count} foreach @reports;
    $summary .= "\n### Failing tests\n\n| Run | Test | Location |\n| --- | --- | --- |\n";
    $summary .= sprintf("| %s | `%s` | `%s` |\n", map { markdown($_) } @$_) foreach @failed;
    $summary .= "\nOnly the first $max_rows failing tests of a run are listed.\n"
      if grep { $_->{failed_count} > $max_rows } @reports;

    # Annotate the failures so that they also show up in the pull request check.
    foreach my $fail (@failed)
    {
      my $message = $fail->[1];

      last if $shown >= $max_annotations;
      $message = substr($message, 0, $max_message) . "..." if length($message) > $max_message;
      printf("::error title=%s::%s: %s\n", command($fail->[2], 1), command($fail->[0]), command($message));
      $shown++;
    }
    printf("::error::%d failing tests, see the job summary\n", $count) if $shown < $count;
  }
}

if (my $file = $ENV{GITHUB_STEP_SUMMARY})
{
  open(my $summary_fh, ">>", $file) or die "cannot write $file: $!\n";
  print $summary_fh $summary;
  close($summary_fh);
}
else
{
  print $summary;
}
