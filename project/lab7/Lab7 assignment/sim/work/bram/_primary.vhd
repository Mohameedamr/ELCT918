library verilog;
use verilog.vl_types.all;
entity bram is
    generic(
        DATA_W          : integer := 16;
        DEPTH           : integer := 4096;
        INIT_FILE       : string  := "init.mem"
    );
    port(
        clk             : in     vl_logic;
        w_en            : in     vl_logic;
        addr            : in     vl_logic_vector;
        data_in         : in     vl_logic_vector;
        data_out        : out    vl_logic_vector
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of DATA_W : constant is 2;
    attribute mti_svvh_generic_type of DEPTH : constant is 2;
    attribute mti_svvh_generic_type of INIT_FILE : constant is 1;
end bram;
