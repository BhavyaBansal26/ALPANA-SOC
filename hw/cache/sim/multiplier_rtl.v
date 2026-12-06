module multiplier (input CLK, input [31:0] A, input [31:0] B, output reg [63:0] P);
  reg [31:0] a_r, b_r;
  always @(posedge CLK) begin a_r <= A; b_r <= B; P <= a_r * b_r; end
endmodule
