// ============================================================================
// Module: keccak_round
// ============================================================================

module keccak_round (
    input  wire [1599:0] round_in,   // 1600-bit đầu vào 
    input  wire [4:0]    round_idx,  // Thứ tự vòng hoán vị 
    output wire [1599:0] round_out   // 1600-bit đầu ra 
);
    `include "keccak_defs.vh"
	 
    // BƯỚC 1: THETA (θ)
	 wire [63:0] C [0:4];
    wire [63:0] D [0:4];
	 wire [63:0] A [0:4][0:4];
	 wire [63:0] B [0:4][0:4];
	 
	 genvar x,y;
    // Lượt 1: C[x] = A[x][0] ^ A[x][1] ^ A[x][2] ^ A[x][3] ^ A[x][4]
	 generate
        for (x = 0; x < 5; x = x + 1) begin : gen_C
            assign C[x] = `LANE(round_in, x, 0) ^ 
                          `LANE(round_in, x, 1) ^ 
                          `LANE(round_in, x, 2) ^ 
                          `LANE(round_in, x, 3) ^ 
                          `LANE(round_in, x, 4);
        end
    // Lượt 2: D[x] = C[(x+4) mod 5] ^ rotl64(C[(x+1) mod 5], 1)
    for (x = 0; x < 5; x = x + 1) begin : gen_D
            assign D[x] = C[(x + 4) % 5] ^ rotl64(C[(x + 1) % 5], 1);
        end

    // Lượt 3: A[x,y] = A[x,y] ^ D[x]
        for (y = 0; y < 5; y = y + 1) begin : gen_theta_y
            for (x = 0; x < 5; x = x + 1) begin : gen_theta_x
                assign A[x][y] = `LANE(round_in, x, y) ^ D[x];
            end
        end

    // BƯỚC 2: RHO (ρ) & PI (π) 
    // Duyệt theo thứ tự tự nhiên (0,0 -> 1,0 -> ...), tính tọa độ Pi tự động

        for (y = 0; y < 5; y = y + 1) begin : gen_rho_pi_y
            for (x = 0; x < 5; x = x + 1) begin : gen_rho_pi_x
                
                wire [63:0] rotated = rotl64(A[x][y], get_rho_offset(x + 5*y));
                
                // B[y, (2x+3y) mod 5] = ROTL64(A[x,y], r[x,y])
                assign B[y][(2*x + 3*y) % 5] = rotated;
                
            end
        end

    // BƯỚC 3 & 4: CHI (χ) & IOTA (ι) -> Từ B tính thẳng ra round_out
        for (y = 0; y < 5; y = y + 1) begin : gen_out_y
            for (x = 0; x < 5; x = x + 1) begin : gen_out_x
                
                if (x == 0 && y == 0) begin
                    // A[0,0] = A[0,0] ^ RC[Ir]
                    assign round_out[63:0] = (B[0][0] ^ ((~B[1][0]) & B[2][0])) ^ get_rc(round_idx);
                end else begin
                    // A[x,y] = B[x,y] ^ ((~B[x+1] mod 5, y]) ^ B[(x+2) mode 5, y])
                    assign round_out[(64 * (5*y + x)) +: 64] = B[x][y] ^ ((~B[(x+1)%5][y]) & B[(x+2)%5][y]);
                end
                
            end
        end
    endgenerate

endmodule