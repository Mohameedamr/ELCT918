library verilog;
use verilog.vl_types.all;
entity tb_bram is
    generic(
        DATA_W          : integer := 16;
        DEPTH           : integer := 4096;
        INIT_FILE       : string  := "../mem/init_w16_d4096.mem"
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of DATA_W : constant is 2;
    attribute mti_svvh_generic_type of DEPTH : constant is 2;
    attribute mti_svvh_generic_type of INIT_FILE : constant is 1;
end tb_bram;
