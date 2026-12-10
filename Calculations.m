clear; clc;

%% 1. Converter Operating Specifications (from EEE4118 Hints & Tips)
P      = 25;          % Power throughput (W)
Vd_min = 300;         % Minimum DC input voltage (V)
Vo     = 15;          % Output voltage (V)
D      = 0.45;        % Max duty cycle at Vd_min
Delta  = 0.45;        % Secondary conduction ratio (D + Delta = 0.9 < 1)
N      = 20;          % Nominal turns ratio (Np / Ns)
ip_pk  = 0.37;        % Peak primary/switch current (A)
is_pk  = 7.41;        % Peak secondary/diode current (A)

%% 2. Material, Winding & Filter Constants
rho       = 1.72e-8;  % Copper resistivity (Ohm*m)
k         = 0.4;      % Winding fill factor (assumed 0.4)
B_sat     = 0.30;     % Practical saturation limit for 3C85 (T)
leak_frac = 0.015;    % Leakage inductance fraction (1.5% of Lp)
dV_rip    = 30e-3;    % Target peak-to-peak output ripple (30 mV)

% Calibrate volumetric Steinmetz constant alpha_v for 3C85
% Benchmark: 250 mW/cm^3 (250,000 W/m^3) at 50 kHz and 200 mT
alpha_v = 250000 / (50e3^1.5 * 0.2^2.5); % ~1.25e-3 W/(m^3 * Hz^1.5 * T^2.5)

% Frequencies to evaluate (Hz)
freqs = [25e3, 50e3, 75e3, 100e3, 250e3];

%% 3. Core Database from Screenshot (3C85 Cores Only; SI Units)
% Format: {Name, Ve [m^3], le [m], Ae [m^2], W [m^2], lw [m], AL_list [H]}
cores = {
    'RM6I',      1090e-9,  29.2e-3,  37.0e-6,  15.7e-6, 31.0e-3, [160, 250, 315, 400]*1e-9;
    'RM8I',      2440e-9,  38.4e-3,  63.0e-6,  30.9e-6, 42.0e-3, [160, 250, 315, 400]*1e-9;
    'RM10I',     4310e-9,  44.6e-3,  96.6e-6,  44.2e-6, 52.0e-3, [160, 250, 315, 400]*1e-9;
    'E42/21/20', 22700e-9, 97.0e-3,  233.0e-6, 255.0e-6, 78.5e-3, 160e-9; % Custom gapped AL
    'E42/21/15', 17300e-9, 97.0e-3,  178.0e-6, 191.0e-6, 87.0e-3, 160e-9; % Custom gapped AL
    'ETD 34',    7630e-9,  78.6e-3,  97.1e-6,  122.0e-6, 60.5e-3, 160e-9; % Custom gapped AL
    'ETD 39',    11500e-9, 92.2e-3,  125.0e-6, 178.0e-6, 69.0e-3, 160e-9; % Custom gapped AL
    'ETD 44',    17800e-9, 103.0e-3, 173.0e-6, 214.0e-6, 77.0e-3, 160e-9; % Gapped from 3500 nH
    'ETD 49',    24000e-9, 114.0e-3, 211.0e-6, 273.0e-6, 85.0e-3, 160e-9  % Gapped from 4000 nH
};

%% 4. Frequency-Dependent System Parameters (Lp, Leakage, Ideal Filter C)
fprintf('=== FREQUENCY-DEPENDENT CONVERTER PARAMETERS (P = %.0f W) ===\n', P);
fprintf('%-10s | %-12s | %-12s | %-15s\n', 'Freq (kHz)', 'Lp (mH)', 'L_leak (uH)', 'C_ideal (uF)');
fprintf('------------------------------------------------------------\n');
for i = 1:length(freqs)
    f = freqs(i);
    Lp_f     = (Vd_min^2 * D^2) / (2 * P * f);
    L_leak_f = leak_frac * Lp_f;
    C_ideal  = (D * P) / (dV_rip * Vo * f);
    fprintf('%-10.0f | %-12.3f | %-12.2f | %-15.2f\n', ...
            f/1e3, Lp_f*1e3, L_leak_f*1e6, C_ideal*1e6);
end
fprintf('*Note: Actual output ripple is ESR-dominated (dV_rip ~ is_pk * rc); use 2-stage LC filter.\n\n');

%% 5. Sweep Across All Cores, AL Values, and Frequencies
results = {};
row = 1;

for c = 1:size(cores, 1)
    c_name = cores{c, 1};
    Ve     = cores{c, 2};
    Ae     = cores{c, 4};
    W      = cores{c, 5};
    lw     = cores{c, 6};
    AL_vec = cores{c, 7};
    
    alpha_core = alpha_v * Ve;
    Ap = W / 2;
    As = W / 2;
    
    for a = 1:length(AL_vec)
        AL = AL_vec(a);
        
        for i = 1:length(freqs)
            f = freqs(i);
            
            % Inductance & Turns
            Lp = (Vd_min^2 * D^2) / (2 * P * f);
            Np = max(1, round(sqrt(Lp / AL)));
            Ns = max(1, round(Np / N));
            
            % Peak Flux Density
            B_pk = (Lp * ip_pk) / (Np * Ae);
            
            % Core Loss & Specific Core Loss
            P_core   = alpha_core * (f^1.5) * (B_pk^2.5);       % W
            P_spec   = (P_core * 1e3) / (Ve * 1e6);            % mW/cm^3
            
            % Winding Resistances & Copper Loss
            Rp       = (rho * (Np^2) * lw) / (k * Ap);         % Ohms
            Rs       = (rho * (Ns^2) * lw) / (k * As);         % Ohms
            P_cu     = (Rp * ip_pk^2 * D)/3 + (Rs * is_pk^2 * Delta)/3; % W
            
            % Total Loss & Thermal Surface Area Requirement (10 cm^2 / W)
            P_tot    = P_core + P_cu;                          % W
            Area_req = P_tot * 10;                             % cm^2
            
            % Validity Check (B_pk < 0.30 T and Specific Core Loss <= 400 mW/cm^3)
            if B_pk <= B_sat && P_spec <= 400
                status = 'OK';
            elseif B_pk > B_sat
                status = 'SATURATED';
            else
                status = 'HIGH LOSS';
            end
            
            % Store in cell array
            results(row, :) = {c_name, AL*1e9, f/1e3, Lp*1e3, Np, Ns, B_pk, ...
                               Rp, Rs*1e3, P_core*1e3, P_cu*1e3, P_tot*1e3, ...
                               P_spec, Area_req, status};
            row = row + 1;
        end
    end
end

%% 6. Display Results as a Clean MATLAB Table
T = cell2table(results, 'VariableNames', ...
    {'Core', 'AL_nH', 'Freq_kHz', 'Lp_mH', 'Np', 'Ns', 'B_pk_T', ...
     'Rp_Ohm', 'Rs_mOhm', 'Pcore_mW', 'Pcu_mW', 'Ptot_mW', ...
     'SpecLoss_mW_cm3', 'ReqArea_cm2', 'Status'});

disp(T);

%% 7. Example Plot: RM8I (AL = 160 nH) Losses vs Frequency
idx_rm8 = strcmp(T.Core, 'RM8I') & (T.AL_nH == 160);
T_rm8 = T(idx_rm8, :);

figure;
plot(T_rm8.Freq_kHz, T_rm8.Pcore_mW, '-o', 'LineWidth', 1.5); hold on;
plot(T_rm8.Freq_kHz, T_rm8.Pcu_mW,   '-s', 'LineWidth', 1.5);
plot(T_rm8.Freq_kHz, T_rm8.Ptot_mW,  '-^', 'LineWidth', 1.5);
grid on;
xlabel('Switching Frequency (kHz)');
ylabel('Power Loss (mW)');
title('RM8I (A_L = 160 nH, k = 0.4) Transformer Losses vs. Frequency');
legend('Core Loss (P_{core})', 'Copper Loss (P_{cu})', 'Total Loss (P_{tot})');
