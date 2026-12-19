library verilog;
use verilog.vl_types.all;
entity mem_ctrl is
    generic(
        DATA_W          : integer := 32;
        ADDR_W          : integer := 14
    );
    port(
        clk             : in     vl_logic;
        rst             : in     vl_logic;
        start           : in     vl_logic;
        pattern         : in     vl_logic_vector(2 downto 0);
        op_write        : in     vl_logic;
        op_read         : in     vl_logic;
        \loop\          : in     vl_logic;
        a_start         : in     vl_logic_vector;
        a_end           : in     vl_logic_vector;
        mem_req         : out    vl_logic;
        mem_we          : out    vl_logic;
        mem_addr        : out    vl_logic_vector;
        mem_wdata       : out    vl_logic_vector;
        mem_rdata       : in     vl_logic_vector;
        mem_ack         : in     vl_logic;
        busy            : out    vl_logic;
        done            : out    vl_logic;
        pass            : out    vl_logic;
        err_count       : out    vl_logic_vector(31 downto 0);
        wr_cycles       : out    vl_logic_vector(31 downto 0);
        rd_cycles       : out    vl_logic_vector(31 downto 0)
    );
    attribute mti_svvh_generic_type : integer;
    attribute mti_svvh_generic_type of DATA_W : constant is 2;
    attribute mti_svvh_generic_type of ADDR_W : constant is 2;
end mem_ctrl;
