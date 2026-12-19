package LaunchEligibility;
use strict;
use warnings;
use Encode qw(encode_utf8);
use File::Basename qw(dirname basename);
use JSON::PP qw(decode_json);
use ProjectScope ();
use Runs ();
use StateDB ();

sub component_row {
    my ($tool,@args) = @_;
    @args = map { utf8::is_utf8($_) ? encode_utf8($_) : $_ } @args;
    open my $fh, '-|', dirname(__FILE__) . "/../$tool", @args or die "Inspect $tool: $!\n";
    local $/;
    my $out = <$fh>;
    close $fh or die "Inspect $tool failed\n";
    return length($out // '') ? decode_json($out) : undef;
}

# Check the action and its workspace in one controller snapshot. Workspace
# ownership uses the stable action ID, while the queue token rotates per launch.
sub authorized {
    my ($request,$dir) = @_;
    my ($project,$instance,$sequence) = map { Runs::quote_sql(utf8::is_utf8($_) ? encode_utf8($_) : $_) }
        (ProjectScope::key(),@$request{qw(instance sequence)});
    my $row = StateDB::query("$Runs::dir/servitor.sqlite3",qq{
        SELECT a.id,a.state,json_extract(a.data,'\$.launch_id') AS launch,
            json_extract(a.data,'\$.recovery.id') AS investigation,
            json_extract(a.data,'\$.claim_token') AS claim_token,
            json_extract(a.data,'\$.queue_id') AS item,json_extract(a.data,'\$.task') AS task,
            json_extract(a.data,'\$.workspace_gate') AS gate,w.owner,w.state AS workspace_state
        FROM actions a LEFT JOIN task_workspaces w
          ON w.project=a.project AND w.task=json_extract(a.data,'\$.task')
        WHERE a.project=$project AND a.instance=$instance AND a.sequence=$sequence
    },1)->[0] or return 0;
    if ($request->{recovery_action}) {
        return $row->{id} eq $request->{recovery_action}
            && $row->{state} =~ /\Arecovery_(?:queued|running)\z/
            && ($row->{investigation} // '') eq $request->{launch_id};
    }
    return 0 unless $row->{state} =~ /\A(?:launch_requested|running)\z/
        && ($row->{launch} // '') eq $request->{launch_id}
        && ($row->{item} // '') eq $request->{queue_id}
        && ($row->{task} // '') eq ($request->{task} // '');
    return 0 unless component_row('queue','first','--id',$request->{queue_id},
        '--state','claimed','--claim-token',$row->{claim_token} // $row->{launch});
    return 1 unless defined $row->{task};
    return ($row->{workspace_state} // '') eq 'open'
        && ($row->{owner} // '') eq $row->{id} && ($row->{gate} // '') eq $dir;
}

sub current {
    my ($request,$dir) = @_;
    return 0 unless ($request->{launch_id} // '') eq basename($dir)
        && defined $request->{instance} && defined $request->{sequence};
    unless ($request->{recovery_action}) {
        return 0 unless defined $request->{queue_id};
        if (defined $request->{task}) {
            my $work = component_row('telos','work','show','--id',$request->{task});
            return 0 unless $work && $work->{state} eq 'open';
        }
    }
    my $visit = component_row('workflow','instance','show','--id',$request->{instance});
    return 0 unless $visit && $visit->{sequence} == $request->{sequence} && authorized($request,$dir);
    if (defined $visit->{refs}{requested_work} || $visit->{predecessor} || ($visit->{refs}{trigger}//'') =~ /\Aquiescence:/) {
        require ProjectWorkflows;
        return 0 if ProjectWorkflows::obsolete_continuation($visit);
    }
    return 1;
}

1;
