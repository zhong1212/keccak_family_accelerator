// ============================================================================
// Header: keccak_defs.vh
// ============================================================================

		`ifndef KECCAK_DEFS_VH
		`define KECCAK_DEFS_VH

		// 1. Trích xuất tọa độ từ mảng 2D vào bus phẳng 1600 bit
		// NIST Standard: Lane(x,y) -> (64 * (x + 5y)).
		`define LANE(state, x, y) state[64*((x) + 5*(y)) +: 64]

		// 2. Rotate-left Function
		function [63:0] rotl64;
			 input [63:0] x;
			 input integer n;
			 begin
				  if (n == 0)
						rotl64 = x;
				  else
						rotl64 = (x << n) | (x >> (64 - n));
			 end
		endfunction


		// 3. Bảng hằng số bước r[x,y]	
		function integer get_rho_offset;
			 input integer idx; // idx = x + 5y
			 begin  
				  case (idx)
						5'h00:   get_rho_offset = 6'h00; // (x, y) = (0, 0), rot = 0
						5'h01:   get_rho_offset = 6'h01; // (x, y) = (1, 0), rot = 1
						5'h02:   get_rho_offset = 6'h3E; // (x, y) = (2, 0), rot = 62
						5'h03:   get_rho_offset = 6'h1C; // (x, y) = (3, 0), rot = 28
						5'h04:   get_rho_offset = 6'h1B; // (x, y) = (4, 0), rot = 27
						5'h05:   get_rho_offset = 6'h24; // (x, y) = (0, 1), rot = 36
						5'h06:   get_rho_offset = 6'h2C; // (x, y) = (1, 1), rot = 44
						5'h07:   get_rho_offset = 6'h06; // (x, y) = (2, 1), rot = 6
						5'h08:   get_rho_offset = 6'h37; // (x, y) = (3, 1), rot = 55
						5'h09:   get_rho_offset = 6'h14; // (x, y) = (4, 1), rot = 20
						5'h0A:   get_rho_offset = 6'h03; // (x, y) = (0, 2), rot = 3
						5'h0B:   get_rho_offset = 6'h0A; // (x, y) = (1, 2), rot = 10
						5'h0C:   get_rho_offset = 6'h2B; // (x, y) = (2, 2), rot = 43
						5'h0D:   get_rho_offset = 6'h19; // (x, y) = (3, 2), rot = 25
						5'h0E:   get_rho_offset = 6'h27; // (x, y) = (4, 2), rot = 39
						5'h0F:   get_rho_offset = 6'h29; // (x, y) = (0, 3), rot = 41
						5'h10:   get_rho_offset = 6'h2D; // (x, y) = (1, 3), rot = 45
						5'h11:   get_rho_offset = 6'h0F; // (x, y) = (2, 3), rot = 15
						5'h12:   get_rho_offset = 6'h15; // (x, y) = (3, 3), rot = 21
						5'h13:   get_rho_offset = 6'h08; // (x, y) = (4, 3), rot = 8
						5'h14:   get_rho_offset = 6'h12; // (x, y) = (0, 4), rot = 18
						5'h15:   get_rho_offset = 6'h02; // (x, y) = (1, 4), rot = 2
						5'h16:   get_rho_offset = 6'h3D; // (x, y) = (2, 4), rot = 61
						5'h17:   get_rho_offset = 6'h38; // (x, y) = (3, 4), rot = 56
						5'h18:   get_rho_offset = 6'h0E; // (x, y) = (4, 4), rot = 14
						default: get_rho_offset = 6'h00;
				  endcase
			 end
		endfunction


		// 4. Bảng hằng số bước RC[ir]
		function [63:0] get_rc;
			 input [4:0] round_idx;
			 begin
				  case (round_idx)
						5'd0:  get_rc = 64'h0000000000000001; // Round 0
						5'd1:  get_rc = 64'h0000000000008082; // Round 1
						5'd2:  get_rc = 64'h800000000000808A; // Round 2
						5'd3:  get_rc = 64'h8000000080008000; // Round 3
						5'd4:  get_rc = 64'h000000000000808B; // Round 4
						5'd5:  get_rc = 64'h0000000080000001; // Round 5
						5'd6:  get_rc = 64'h8000000080008081; // Round 6
						5'd7:  get_rc = 64'h8000000000008009; // Round 7
						5'd8:  get_rc = 64'h000000000000008A; // Round 8
						5'd9:  get_rc = 64'h0000000000000088; // Round 9
						5'd10: get_rc = 64'h0000000080008009; // Round 10
						5'd11: get_rc = 64'h000000008000000A; // Round 11
						5'd12: get_rc = 64'h000000008000808B; // Round 12
						5'd13: get_rc = 64'h800000000000008B; // Round 13
						5'd14: get_rc = 64'h8000000000008089; // Round 14
						5'd15: get_rc = 64'h8000000000008003; // Round 15
						5'd16: get_rc = 64'h8000000000008002; // Round 16
						5'd17: get_rc = 64'h8000000000000080; // Round 17
						5'd18: get_rc = 64'h000000000000800A; // Round 18
						5'd19: get_rc = 64'h800000008000000A; // Round 19
						5'd20: get_rc = 64'h8000000080008081; // Round 20
						5'd21: get_rc = 64'h8000000000008080; // Round 21
						5'd22: get_rc = 64'h0000000080000001; // Round 22
						5'd23: get_rc = 64'h8000000080008008; // Round 23
						default: get_rc = 64'h0000000000000000;
				  endcase
			 end
		endfunction

		`endif // KECCAK_DEFS_VH


