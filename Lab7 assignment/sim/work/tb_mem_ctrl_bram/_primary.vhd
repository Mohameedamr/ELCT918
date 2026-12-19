library verilog;
use verilog.vl_types.all;
entity tb_mem_ctrl_bram is
    generic(
        DATA_W          : integer := 32;
        DEPTH           : integer := 1024
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of DATA_W : constant is 2;
    attribute mti_svvh_generic_type of DEPTH : constant is 2;
end tb_mem_ctrl_bram;
