\pset format unaligned
\pset tuples_only on
select from_status||' -> '||to_status||' : '||allowed_actors::text from draft_transitions where from_status in ('drafted','inspecting','needs_fix','awaiting_approval','approved','needs_recheck') order by 1;
