library verilog;
use verilog.vl_types.all;
entity bram_if is
    generic(
        DATA_W          : integer := 32;
        DEPTH           : integer := 16384;
        INIT_FILE       : string  := ""
    );
    port(
        clk             : in     vl_logic;
        rst             : in     vl_logic;
        req             : in     vl_logic;
        we              : in     vl_logic;
        addr            : in     vl_logic_vector;
        wdata           : in     vl_logic_vector;
        rdata           : out    vl_logic_vector;
        ack             : out    vl_logic
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of DATA_W : constant is 2;
    attribute mti_svvh_generic_type of DEPTH : constant is 2;
    attribute mti_svvh_generic_type of INIT_FILE : constant is 1;
end bram_if;
