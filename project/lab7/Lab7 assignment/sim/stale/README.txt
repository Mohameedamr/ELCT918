These two CSVs are from the first version of sweep_pe_array.tcl, which counted
primitives with get_cells. Their LUT figures are wrong (e.g. 98.4 % at
N_PE = 128 where the true figure is 114.0 %). Kept only for the record.
Use ../pe_sweep_from_reports.csv instead: the same synthesis runs, re-parsed
from report_utilization by scripts/parse_util_reports.py.
