`timescale 1ns/1ps
module tb_seq_det_10110;

  logic clk = 0;
  logic rst_n;
  logic din;
  logic din_valid;
  logic ovlp_en;
  logic mealy_out;
  logic moore_out;

  // Clock Generation (100 MHz -> 10 ns period)
  always #5 clk = ~clk;

  // Instantiate DUT
  seq_det_10110 dut (.*);

  //============================================================================
  // 1. Shift-Register Golden Reference Model (Scoreboard)
  //============================================================================
  logic [4:0] mealy_shreg;
  int         valid_cnt;
  logic       exp_mealy, exp_moore;

  wire [4:0] curr_window = {mealy_shreg[3:0], din};
  assign exp_mealy = din_valid && (valid_cnt >= 4) && (curr_window == 5'b10110);

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      mealy_shreg <= 5'b0;
      valid_cnt   <= 0;
      exp_moore   <= 1'b0;
    end else if (din_valid) begin
      exp_moore <= exp_mealy;

      if (exp_mealy && !ovlp_en) begin
        mealy_shreg <= 5'b0;
        valid_cnt   <= 0;
      end else begin
        mealy_shreg <= curr_window;
        valid_cnt   <= (valid_cnt < 5) ? valid_cnt + 1 : 5;
      end
    end
  end


  property p_mealy_to_moore_delay;
    @(posedge clk) disable iff (!rst_n)
    (din_valid && mealy_out) |=> moore_out;
  endproperty
  assert property (p_mealy_to_moore_delay)
    else $error("SVA Failed: Moore did not follow Mealy by 1 cycle!");

  // Property 2: Mealy output can never assert unless din_valid=1 and din=0
  property p_mealy_valid_qual;
    @(posedge clk) disable iff (!rst_n)
    mealy_out |-> (din_valid && (din == 1'b0));
  endproperty
  assert property (p_mealy_valid_qual)
    else $error("SVA Failed: Mealy asserted illegally!");

  //============================================================================
  // 3. Functional Coverage (With ignore_bins for 100% Closure)
  //============================================================================
`ifndef VERILATOR
  covergroup cg_fsm @(posedge clk iff (rst_n && din_valid));
    option.per_instance = 1;

    cp_mealy_state: coverpoint dut.mealy_state {
      // Mealy only uses 5 states; ignore the 6th Moore-only state
      ignore_bins unused_moore_state = {dut.S_10110};
    }
    cp_moore_state: coverpoint dut.moore_state;
    cp_ovlp_mode:   coverpoint ovlp_en;
    cx_mode_match:  cross cp_ovlp_mode, cp_moore_state;
  endgroup
  cg_fsm cg_inst = new();
`endif
  integer trace_fd, cycle=0;
  integer hits, sample_count, test_id;
  integer mealy_errors=0, moore_errors=0;
  string path;
  logic [15:0] rng=16'hace1;

  task automatic restart(input integer id);
    @(negedge clk);
    rst_n=0; din_valid=0; test_id=id;
    @(negedge clk);
    rst_n=1; hits=0; sample_count=0;
  endtask

  // Drive on falling edges. Sample both outputs just before the accepting edge.
  task automatic beat(input bit b, valid, mode);
    @(negedge clk);
    din=b; din_valid=valid; ovlp_en=mode;
    #4;
    cycle++;
    if (mealy_out !== exp_mealy) mealy_errors++;
    if (moore_out !== exp_moore) moore_errors++;
    if (mealy_out) hits++;
    sample_count+=valid;
    $fdisplay(trace_fd,"%0d,%0d,%0d,%0d,%0b,%0b,%0b,%0b,%0b,%0b,%0b",
              test_id,cycle,sample_count,$time, din,din_valid,ovlp_en,
              mealy_out,exp_mealy,moore_out,exp_moore);
  endtask

  task automatic stream(input logic [12:0] bits, input int count, input bit mode);
    for(int i=count-1;i>=0;i--) beat(bits[i],1,mode);
  endtask

  initial begin
    if (!$value$plusargs("csv=%s",path)) $fatal;
    trace_fd=$fopen(path,"w");
    if (!trace_fd) $fatal;
    $fdisplay(trace_fd,"test,sample,accepted,time_ns,din,valid,mode,mealy,expected_mealy,moore,expected_moore");
    if ($value$plusargs("vcd=%s",path)) begin
      $dumpfile(path); $dumpvars(0,tb_seq_det_10110);
    end
    rst_n=0; din_valid=0; din=0; ovlp_en=0;
    for(int mode=0;mode<2;mode++) begin
      restart(mode);
      stream(13'b1011011010110,13,mode);
      if (hits!=(mode?3:2)) $fatal(1,"Directed match count");
      beat(0,0,mode);
    end
    for(int mode=0;mode<2;mode++) begin
      restart(2+mode);
      stream(13'b10110,5,mode);
      beat(0,0,!mode); beat(1,0,!mode);
      stream(13'b110,3,!mode);
      beat(0,1,!mode);
    end
    restart(4);
    stream(13'b1011,4,1);
    restart(5);
    stream(13'b0,1,1);
    for(int i=0;i<4096;i++) begin
      rng={rng[14:0],rng[15]^rng[13]^rng[12]^rng[10]};
      beat(rng[0],rng[5],rng[8]);
    end
    beat(0,0,0);
    $fclose(trace_fd);
    $display("Checked %0d samples; Mealy errors=%0d Moore errors=%0d",cycle,mealy_errors,moore_errors);
    if (mealy_errors || moore_errors) $fatal(1,"Scoreboard mismatch");
    $finish;
  end
endmodule
