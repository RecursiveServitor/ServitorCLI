package WorkflowComparison;
use strict;
use warnings;
use Digest::SHA ();
use File::Copy qw(copy);
use File::Temp ();
use JSON::PP ();
use ExecutionResult ();
use Runs ();
use StateDB ();
use TelosObligations ();
use WorkflowCheck ();
use WorkflowProposal ();
use WorkflowDispatch ();
use WorkflowReplay ();

my $json=JSON::PP->new->canonical->utf8;
sub sql { TelosObligations::quote($_[0]) }

sub lookup {
    my ($db,$id,$case)=@_;
    die "Supply --id and --case\n" unless TelosObligations::token($id) && TelosObligations::token($case);
    return unless -f $db && @{StateDB::query($db,"SELECT 1 FROM sqlite_master WHERE name='workflow_comparisons'",1)};
    my $where='project='.TelosObligations::project().' AND operation_id='.sql($id).' AND case_name='.sql($case);
    my ($row)=@{StateDB::query($db,"SELECT * FROM workflow_comparisons WHERE $where",1)};
    return unless $row;
    my $capture=JSON::PP->new->decode($row->{capture});
    die "Comparison capture changed\n" unless WorkflowReplay::digest($capture->{runs}) eq $capture->{digest};
    $row->{capture}=$capture;
    return $row;
}

sub authority {
    my ($path,$digest,$name,$commit)=@_;
    die "Supply --grant PATH\n" unless defined $path && -f $path;
    open my $fh,'<:raw',$path or die "$path: $!";
    my $grant=JSON::PP::decode_json(do { local $/; <$fh> });
    die "Missing or changed comparison grant\n" unless ref($grant) eq 'HASH' && keys(%$grant)==3
        && ($grant->{proposal_digest}//'') eq $digest && ($grant->{case}//'') eq $name
        && TelosObligations::object_id($grant->{commit}) && (!defined $commit || $commit eq $grant->{commit});
    return $grant->{commit};
}

sub command {
    my ($input,@argv)=@_;
    my ($status,$output,$error)=WorkflowCheck::command($input,@argv);
    die "$argv[0] failed ($status): $error\n" if $status;
    return $output;
}

# Materialize the same committed tree in two private directories. No live
# Git metadata, project configuration outside the commit or host state mounts.
sub checkout {
    my ($dir,$commit)=@_;
    local %ENV=%ENV;
    delete @ENV{grep { /^GIT_/ } keys %ENV};
    @ENV{qw(GIT_CONFIG_GLOBAL GIT_CONFIG_SYSTEM GIT_TERMINAL_PROMPT)}=('/dev/null','/dev/null',0);
    my $repo="$dir/repository";
    command('',qw(git clone --quiet --no-local --no-checkout --template= --),Runs::project(),$repo);
    die "Grant must identify a Git commit\n" unless command('','git','-C',$repo,'cat-file','-t',$commit) eq "commit\n";
    command('','git','-C',$repo,'read-tree',$commit);
    mkdir "$dir/project" or die $!;
    command('','git','-C',$repo,'checkout-index','--all',"--prefix=$dir/project/");
    mkdir "$dir/state" or die $!;
}

sub sandbox {
    my ($bwrap,$dir)=@_;
    my @mounts=map { ('--ro-bind',$_,$_) } grep { -d } qw(/usr /bin /lib /lib64);
    return ('timeout','-k','2','45','prlimit','--fsize=4194304:4194304','--',$bwrap,
        qw(--unshare-all --unshare-user --disable-userns --die-with-parent --new-session --cap-drop ALL --clearenv),
        @mounts,qw(--dev /dev --proc /proc --tmpfs /tmp),
        '--bind',"$dir/project",'/project','--bind',"$dir/state",'/state',
        qw(--chdir /project --setenv PATH /usr/bin:/bin --setenv HOME /state --setenv XDG_STATE_HOME /state));
}

sub prepare {
    my ($dir,$pinned,$commit,$bwrap,$evidence)=@_;
    mkdir $dir or die $!;
    my $policy=$pinned->{policy};
    die "Comparison requires a local workflow without role bindings or children\n"
        if exists $policy->{role_bindings} || keys %{$policy->{children}//{}};
    my %executors;
    for my $visit (@{$pinned->{artifact}{definition}{states}}) {
        next if grep { $_ eq $visit } @{$pinned->{artifact}{definition}{terminal}//[]};
        my $stage=$policy->{states}{$visit};
        die "Unsupported comparison stage $visit: expected local executor and outcomes only\n"
            unless $stage && $stage->{executor} && $stage->{executor_digest}
                && !grep { !/\A(?:executor|executor_digest|outcomes)\z/ } keys %$stage;
        my $copy="$dir/$stage->{executor_digest}";
        unless (-e $copy) {
            die "Executor unavailable for $visit\n" unless -f $stage->{executor} && -x _
                && copy($stage->{executor},$copy);
            open my $fh,'<:raw',$copy or die $!;
            die "Pinned executor changed for $visit\n"
                unless Digest::SHA->new(256)->addfile($fh)->hexdigest eq $stage->{executor_digest};
            chmod 0500,$copy or die $!;
        }
        $executors{$visit}=$copy;
    }
    my @sandbox=sandbox($bwrap,$dir);
    if (defined $evidence) {
        die "Ambiguous sandbox input\n" if defined $commit;
        mkdir "$dir/$_" or die $! for qw(project state);
        open my $fh,'>:raw',"$dir/evidence" or die $!;
        print {$fh} $evidence or die $!;
        close $fh or die $!;
        push @sandbox,'--ro-bind',"$dir/evidence",'/evidence.json';
    } else {
        checkout($dir,$commit);
    }
    command('',@sandbox,'--','/bin/true');
    return {dir=>$dir,executors=>\%executors,sandbox=>\@sandbox};
}

sub run {
    my ($root,$side,$pinned,$inputs,$authorize)=@_;
    my $dir=$side->{dir};
    local $ENV{XDG_STATE_HOME}="$dir/controller";
    my $workflow=sub {
        my ($data,@args)=@_;
        my $output=command($json->encode($data),"$root/workflow",@args);
        return JSON::PP::decode_json($output);
    };
    my $refs=sub {
        open my $fh,'>:raw',"$dir/refs" or die $!;
        print {$fh} $json->encode($_[0]) or die $!;
        close $fh or die $!;
        return ('--refs-file',"$dir/refs");
    };
    my $policy=$pinned->{policy};
    $workflow->($pinned->{artifact}{definition},qw(definition publish --expected 0 --file - --id),$policy->{definition});
    my $instance=$workflow->({},qw(instance start --id trial --revision 1 --definition),$policy->{definition},$refs->($inputs));
    my @history;
    until ($instance->{terminal}) {
        die "Comparison visit budget exhausted\n" if @history>=64;
        my $visit=$instance->{state};
        my $stage=$policy->{states}{$visit};
        my $seq=$instance->{sequence};
        my $request={instance=>'trial',definition=>$policy->{definition},revision=>1,visit=>$visit,
            sequence=>$seq,refs=>WorkflowDispatch::visit_refs($instance,\@history),cwd=>'/project',executor=>'/executor',
            launch_id=>"trial-$seq",queue_id=>"trial-$seq"};
        $authorize->();
        my $result=JSON::PP::decode_json(command($json->encode($request),@{$side->{sandbox}},
            '--ro-bind',$side->{executors}{$visit},'/executor','--','/executor'));
        die "Invalid comparison result at $visit\n" unless ExecutionResult::valid_result($result);
        my $edge=$stage->{outcomes}{$result->{outcome}};
        die "Unmapped comparison outcome at $visit\n" unless defined $edge;
        my $transition=$workflow->({},qw(transition apply --id trial --expected),$seq,
            '--operation-id',"step-$seq",'--name',$edge,$refs->($result->{refs}));
        push @history,{visit=>$visit,sequence=>$seq,outcome=>$result->{outcome},
            transition=>$edge,destination=>$transition->{destination},refs=>$result->{refs}};
        $instance=$workflow->({},qw(instance show --id trial));
    }
    return {terminal=>$instance->{state},refs=>WorkflowDispatch::visit_refs($instance,\@history),history=>\@history};
}

sub execute {
    my ($db,$root,$id,$name,$path)=@_;
    my $existing=lookup($db,$id,$name);
    return $existing if $existing;
    my ($proposal)=WorkflowProposal::records($db,$id);
    my $snapshot=$proposal->{snapshot};
    my $case=$snapshot->{request}{cases}{$name} or die "Unknown comparison case\n";
    die "Only local comparison cases with empty grants are supported\n" if keys %{$case->{grants}};
    die "Comparison requires string refs without Work handoffs\n"
        if exists $case->{inputs}{work} || grep { !defined || ref || !length || index($_,"\0")>=0 } values %{$case->{inputs}};
    my $digest=$proposal->{digest};
    my $commit=authority($path,$digest,$name);
    my $authorize=sub { authority($path,$digest,$name,$commit) };
    my $bwrap=WorkflowCheck::executable('bwrap') or die "Comparison requires Bubblewrap\n";
    my $temp=File::Temp->newdir;
    my %sides;
    for my $label (qw(current proposed)) {
        my $policy=$snapshot->{$label};
        push @{$sides{WorkflowReplay::digest($policy)}},prepare("$temp/$label",$policy,$commit,$bwrap);
    }
    my $capture=WorkflowReplay::capture_many(case=>$case,
        runner=>{id=>'local-workflow-v1',commit=>$commit,proposal_digest=>$digest,case=>$name},
        current=>$snapshot->{current},proposals=>{proposed=>$snapshot->{proposed}},
        run=>sub {
            my (undef,$policy,$copy)=@_;
            my $side=shift @{$sides{WorkflowReplay::digest($policy)}};
            return run($root,$side,$policy,$copy->{inputs},$authorize);
        });
    undef $temp;
    my $values=join(',',TelosObligations::project(),map { sql($_) } ($id,$name,$digest,$json->encode($capture)));
    StateDB::transaction($db,"INSERT INTO workflow_comparisons VALUES($values,unixepoch());");
    return lookup($db,$id,$name);
}

1;
