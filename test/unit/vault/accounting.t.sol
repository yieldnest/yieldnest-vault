// SPDX-License-Identifier: BSD-3-Clause
pragma solidity ^0.8.24;

import {Test} from "lib/forge-std/src/Test.sol";
import {Vault} from "src/Vault.sol";
import {MainnetContracts as MC} from "script/Contracts.sol";
import {MainnetActors} from "script/Actors.sol";
import {Etches} from "test/unit/helpers/Etches.sol";
import {WETH9} from "test/unit/mocks/MockWETH.sol";
import {SetupVault} from "test/unit/helpers/SetupVault.sol";
import {IERC20} from "src/Common.sol";
import {AssertUtils} from "test/utils/AssertUtils.sol";
import {IProvider} from "src/interface/IProvider.sol";
import {console} from "lib/forge-std/src/console.sol";
import {FeeHooks} from "src/hooks/FeeHooks.sol";
import {IVault} from "src/interface/IVault.sol";
import {Math} from "src/Common.sol";
import {IHooks} from "src/interface/IHooks.sol";
import {IFeeHooks} from "src/interface/IFeeHooks.sol";
import {ProcessorUtils} from "test/utils/ProcessorUtils.sol";

import {MockNoOpHooks} from "test/unit/mocks/MockNoOpHooks.sol";

contract MockAccountingIncreaseGuard is MockNoOpHooks {
    error IncreaseExceedsFivePercent(uint256 beforeAssets, uint256 afterAssets);

    constructor(IVault vault_) MockNoOpHooks(vault_) {}

    function afterProcessAccounting(AfterProcessAccountingParams memory params) external view override onlyVault {
        uint256 beforeAssets = params.totalAssetsBeforeAccounting;
        if (params.totalAssetsAfterAccounting > beforeAssets + beforeAssets / 20) {
            revert IncreaseExceedsFivePercent(beforeAssets, params.totalAssetsAfterAccounting);
        }
    }
}

contract VaultAccountingUnitTest is Test, AssertUtils, MainnetActors, Etches {
    using Math for uint256;

    Vault public vaultImplementation;

    Vault public vault;
    WETH9 public weth;

    address public alice = address(0x1);
    address public bob = address(0x2);
    uint256 public constant INITIAL_BALANCE = 1_000_000 ether;

    function setUp() public {
        SetupVault setupVault = new SetupVault();
        (vault, weth) = setupVault.setup();

        // Give Alice some tokens
        deal(alice, INITIAL_BALANCE);
        weth.deposit{value: INITIAL_BALANCE}();
        weth.transfer(alice, INITIAL_BALANCE);

        // Approve vault to spend Alice's tokens
        vm.prank(alice);
        weth.approve(address(vault), type(uint256).max);

        // Give Bob some tokens
        deal(bob, INITIAL_BALANCE);
        vm.prank(bob);
        weth.deposit{value: INITIAL_BALANCE}();
        vm.prank(bob);
        weth.approve(address(vault), type(uint256).max);
    }

    function allocateToBuffer(uint256 amount) public {
        address[] memory targets = new address[](2);
        targets[0] = MC.WETH;
        targets[1] = MC.BUFFER;

        uint256[] memory values = new uint256[](2);
        values[0] = 0;
        values[1] = 0;

        bytes[] memory data = new bytes[](2);
        data[0] = abi.encodeWithSignature("approve(address,uint256)", vault.buffer(), amount);
        data[1] = abi.encodeWithSignature("deposit(uint256,address)", amount, address(vault));

        vm.prank(PROCESSOR);
        vault.processor(targets, values, data);
    }

    function test_AccountingGuard_allowsLiveToCachedSwitchAfterPrincipalDeposit() public {
        MockAccountingIncreaseGuard guard = new MockAccountingIncreaseGuard(IVault(address(vault)));
        IHooks.Config memory config;
        config.afterProcessAccounting = true;
        guard.setConfig(config);
        vm.prank(HOOKS_MANAGER);
        vault.setHooks(address(guard));

        vm.prank(alice);
        vault.deposit(100 ether, alice);
        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(true);
        vm.prank(bob);
        vault.deposit(50 ether, bob);

        // Only principal changed. Switching modes should establish the 150 WETH baseline.
        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(false);
        assertFalse(vault.alwaysComputeTotalAssets());
        assertEq(vault.totalBaseAssets(), 150 ether);
    }

    function test_Vault_Accounting_convertToShares(uint256 assets, bool alwaysComputeTotalAssets) public {
        if (assets < 10) return;
        if (assets > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        uint256 shares = vault.convertToShares(assets);
        assertEq(shares, vault.previewDeposit(assets), "Shares should match previewDeposit");
    }

    function test_Vault_Accounting_convertToAssets(uint256 shares, bool alwaysComputeTotalAssets) public {
        if (shares < 10) return;
        if (shares > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        uint256 assets = vault.convertToAssets(shares);
        assertEq(assets, vault.previewRedeem(shares), "Assets should match previewRedeem");
    }

    function test_Vault_Accounting_totalAssets_afterDeposit(uint256 depositAmount, bool alwaysComputeTotalAssets)
        public
    {
        if (depositAmount < 10) return;
        if (depositAmount > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        vm.prank(alice);
        vault.deposit(depositAmount, alice);
        uint256 totalAssets = vault.totalAssets();
        assertEq(totalAssets, depositAmount, "Total assets should match the deposit amount");
    }

    function test_Vault_Accounting_totalAssets_afterMultipleDeposits(
        uint256 depositAmount1,
        uint256 depositAmount2,
        bool alwaysComputeTotalAssets
    ) public {
        if (depositAmount1 < 10 || depositAmount2 < 10) return;
        if (depositAmount1 > 50_000 ether || depositAmount2 > 50_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        vm.prank(alice);
        vault.deposit(depositAmount1, alice);
        vm.prank(alice);
        vault.deposit(depositAmount2, alice);
        uint256 totalAssets = vault.totalAssets();
        assertEq(totalAssets, depositAmount1 + depositAmount2, "Total assets should match the sum of deposit amounts");
    }

    function test_Vault_Accounting_totalAssets_afterWithdraw(
        uint256 depositAmount,
        uint256 withdrawAmount,
        bool alwaysComputeTotalAssets
    ) public {
        if (depositAmount < 10 || withdrawAmount < 10) return;
        if (depositAmount > 100_000 ether || withdrawAmount > depositAmount) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        vm.prank(alice);
        vault.deposit(depositAmount, alice);

        allocateToBuffer(depositAmount);

        vm.prank(alice);
        vault.withdraw(withdrawAmount, alice, alice);
        uint256 totalAssets = vault.totalAssets();
        assertEq(
            totalAssets,
            depositAmount - withdrawAmount,
            "Total assets should match the remaining amount after withdrawal"
        );
    }

    function test_Vault_Accounting_totalAssets_afterMultipleWithdrawals(
        uint256 depositAmount,
        uint256 withdrawAmount1,
        uint256 withdrawAmount2,
        bool alwaysComputeTotalAssets
    ) public {
        if (depositAmount > 100_000 ether) return;
        if (withdrawAmount1 > 100_000 ether) return;
        if (withdrawAmount2 > 100_000 ether) return;
        if (depositAmount < 10 || withdrawAmount1 < 10 || withdrawAmount2 < 10) return;
        if (withdrawAmount1 + withdrawAmount2 > depositAmount) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        vm.prank(alice);
        vault.deposit(depositAmount, alice);

        allocateToBuffer(depositAmount);

        vm.prank(alice);
        vault.withdraw(withdrawAmount1, alice, alice);
        vm.prank(alice);
        vault.withdraw(withdrawAmount2, alice, alice);
        uint256 totalAssets = vault.totalAssets();
        assertEq(
            totalAssets,
            depositAmount - withdrawAmount1 - withdrawAmount2,
            "Total assets should match the remaining amount after multiple withdrawals"
        );
    }

    function test_Vault_Accounting_totalSupply_afterDeposit(uint256 depositAmount, bool alwaysComputeTotalAssets)
        public
    {
        if (depositAmount < 10) return;
        if (depositAmount > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        vm.prank(alice);
        vault.deposit(depositAmount, alice);
        uint256 totalSupply = vault.totalSupply();
        assertEq(totalSupply, depositAmount, "Total supply should match the deposit amount");
    }

    function test_Vault_Accounting_totalSupply_afterMultipleDeposits(
        uint256 depositAmount1,
        uint256 depositAmount2,
        bool alwaysComputeTotalAssets
    ) public {
        if (depositAmount1 < 10 || depositAmount2 < 10) return;
        if (depositAmount1 > 100_000 ether || depositAmount2 > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        vm.prank(alice);
        vault.deposit(depositAmount1, alice);
        vm.prank(alice);
        vault.deposit(depositAmount2, alice);
        uint256 totalSupply = vault.totalSupply();
        assertEq(totalSupply, depositAmount1 + depositAmount2, "Total supply should match the sum of deposit amounts");
    }

    function test_Vault_Accounting_totalSupply_afterWithdraw(uint256 depositAmount, bool alwaysComputeTotalAssets)
        public
    {
        if (depositAmount < 10) return;
        if (depositAmount > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        uint256 bufferRatio = 5;

        vm.startPrank(alice);
        weth.approve(address(vault), depositAmount);
        vault.deposit(depositAmount, alice);
        vm.stopPrank();

        allocateToBuffer(depositAmount / bufferRatio);

        vm.startPrank(alice);
        uint256 maxWithdraw = vault.maxWithdraw(alice);
        vault.withdraw(maxWithdraw, alice, alice);
        uint256 totalSupply = vault.totalSupply();
        assertEq(
            totalSupply, depositAmount - maxWithdraw, "Total supply should match the remaining amount after withdrawal"
        );
        vm.stopPrank();
    }

    function test_Vault_Accounting_totalSupply_afterMultipleWithdrawals(
        uint256 depositAmount,
        bool alwaysComputeTotalAssets
    ) public {
        if (depositAmount < 10) return;
        if (depositAmount > 100_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(alwaysComputeTotalAssets);

        uint256 bufferRatio = 5;

        uint256 withdrawAmount1 = vault.maxWithdraw(alice) / 3;
        uint256 withdrawAmount2 = vault.maxWithdraw(alice) / 7;

        vm.prank(alice);
        vault.deposit(depositAmount, alice);

        allocateToBuffer(depositAmount / bufferRatio);

        vm.prank(alice);
        vault.withdraw(withdrawAmount1, alice, alice);
        vm.prank(alice);
        vault.withdraw(withdrawAmount2, alice, alice);
        uint256 totalSupply = vault.totalSupply();
        assertEq(
            totalSupply,
            depositAmount - withdrawAmount1 - withdrawAmount2,
            "Total supply should match the remaining amount after multiple withdrawals"
        );
    }

    function test_Vault_convertToAssets_multipleDepositsAndTransfers_withAlwaysComputeTotalAssets(uint256 rand)
        public
    {
        if (rand < 1 || rand > 10_000 ether) return;

        vm.prank(ASSET_MANAGER);
        vault.setAlwaysComputeTotalAssets(true);
        // Fee hooks must be disabled when alwaysComputeTotalAssets is enabled
        vm.prank(HOOKS_MANAGER);
        vault.setHooks(address(0));

        uint256 depositAmountWETH = rand;
        uint256 depositAmountSTETH = rand;

        bool success = false;
        uint256 expectedTotalAssets = 0;
        uint256 expectedTotalSupply = 0;

        address steth = MC.STETH;

        // Approve and deposit WETH : 1000 ether
        vm.startPrank(alice);
        weth.approve(address(vault), depositAmountWETH);
        uint256 shares = vault.deposit(depositAmountWETH, alice);
        expectedTotalAssets += depositAmountWETH;
        expectedTotalSupply += shares;
        vm.stopPrank();

        // Approve and deposit STETH :
        vm.startPrank(alice);
        deal(alice, depositAmountSTETH);
        (success,) = MC.STETH.call{value: depositAmountSTETH}("");
        uint256 aliceStEthDepositAmount = IERC20(steth).balanceOf(alice);

        IERC20(steth).approve(address(vault), aliceStEthDepositAmount);
        shares = vault.depositAsset(steth, aliceStEthDepositAmount, alice);
        expectedTotalAssets += vault.previewRedeem(shares);
        expectedTotalSupply += shares;

        // Direct transfer of WETH to the vault
        deal(MC.WETH, address(alice), depositAmountWETH);
        IERC20(MC.WETH).transfer(address(vault), depositAmountWETH);
        expectedTotalAssets += depositAmountWETH;

        // Direct transfer of STETH to the vault
        deal(alice, depositAmountSTETH);
        (success,) = MC.STETH.call{value: depositAmountSTETH}("");
        uint256 aliceStEthDepositAmount2 = IERC20(steth).balanceOf(alice);

        uint256 rate = IProvider(MC.PROVIDER).getRate(MC.STETH);
        expectedTotalAssets += (aliceStEthDepositAmount2 * rate) / (10 ** 18);

        IERC20(steth).transfer(address(vault), aliceStEthDepositAmount2);

        vault.processAccounting();

        uint256 totalAssets = vault.totalAssets();
        uint256 totalSupply = vault.totalSupply();

        assertEqThreshold(totalAssets, expectedTotalAssets, 5000, "totalAssets should be expectedAssets");
        assertEqThreshold(totalSupply, expectedTotalSupply, 5000, "totalSupply should be expectedSupply");
    }

    function test_Vault_convertToAssets_multipleDepositsAndTransfers(uint256 rand) public {
        rand = bound(rand, 100 wei, 10_000 ether);

        uint256 depositAmountWETH = rand;
        uint256 depositAmountSTETH = rand;

        bool success = false;
        uint256 expectedTotalAssets = 0;
        uint256 expectedTotalSupply = 0;
        uint256 yieldEarned = 0;

        address steth = MC.STETH;

        // Approve and deposit WETH : 1000 ether
        vm.startPrank(alice);
        weth.approve(address(vault), depositAmountWETH);
        uint256 shares = vault.deposit(depositAmountWETH, alice);
        expectedTotalAssets += depositAmountWETH;
        expectedTotalSupply += shares;
        vm.stopPrank();

        // Approve and deposit STETH :
        vm.startPrank(alice);
        deal(alice, depositAmountSTETH);
        (success,) = MC.STETH.call{value: depositAmountSTETH}("");
        uint256 aliceStEthDepositAmount = IERC20(steth).balanceOf(alice);

        IERC20(steth).approve(address(vault), aliceStEthDepositAmount);
        shares = vault.depositAsset(steth, aliceStEthDepositAmount, alice);
        expectedTotalAssets += vault.previewRedeem(shares);
        expectedTotalSupply += shares;

        // Direct transfer of WETH to the vault
        deal(MC.WETH, address(alice), depositAmountWETH);
        IERC20(MC.WETH).transfer(address(vault), depositAmountWETH);
        expectedTotalAssets += depositAmountWETH;
        yieldEarned += depositAmountWETH;
        // Direct transfer of STETH to the vault
        deal(alice, depositAmountSTETH);
        (success,) = MC.STETH.call{value: depositAmountSTETH}("");
        uint256 aliceStEthDepositAmount2 = IERC20(steth).balanceOf(alice);

        uint256 rate = IProvider(MC.PROVIDER).getRate(MC.STETH);
        expectedTotalAssets += (aliceStEthDepositAmount2 * rate) / (10 ** 18);
        yieldEarned += (aliceStEthDepositAmount2 * rate) / (10 ** 18);

        IERC20(steth).transfer(address(vault), aliceStEthDepositAmount2);
        uint256 performanceFeeShares;
        uint256 performanceFeeAmount;
        {
            address hooks = address(vault.hooks());
            uint256 performanceFee = FeeHooks(hooks).performanceFee();
            performanceFeeAmount = (yieldEarned * performanceFee) / 1e18;
        }
        uint256 vaultTotalSupplyBefore = vault.totalSupply();
        vault.processAccounting();
        {
            uint256 vaultTotalSupplyAfter = vault.totalSupply();
            performanceFeeShares = vaultTotalSupplyAfter - vaultTotalSupplyBefore;
            assertApproxEqAbs(
                vaultTotalSupplyAfter,
                vaultTotalSupplyBefore + performanceFeeShares,
                1,
                "vault total supply should be equal to vault total supply before plus performance fee shares"
            );

            assertLe(
                vault.convertToAssets(performanceFeeShares),
                performanceFeeAmount,
                "performance fee shares should be less than or equal to performance fee amount"
            );

            // The error is proportionate to the multiplication factor of the exchange rate
            // The reason for this is that the shares minted are inversely proportionate
            // to to the exchange rate
            // Therefore if exchange rate increases a lot the amount of shares minted will be less
            // higher rate increase means higher error
            assertApproxEqAbs(
                vault.convertToAssets(performanceFeeShares),
                performanceFeeAmount,
                1e5,
                "performance fee shares should be equal to performance fee amount"
            );
        }
        address performanceFeeRecipient = IFeeHooks(address(vault.hooks())).performanceFeeRecipient();
        assertApproxEqAbs(
            vault.balanceOf(performanceFeeRecipient),
            performanceFeeShares,
            1,
            "fee manager balance should be equal to performance fee shares"
        );

        uint256 totalAssets = vault.totalAssets();
        uint256 totalSupply = vault.totalSupply();

        assertEqThreshold(totalAssets, expectedTotalAssets, 5000, "totalAssets should be expectedAssets");
        assertEqThreshold(
            totalSupply, expectedTotalSupply + performanceFeeShares, 5000, "totalSupply should be expectedSupply"
        );
    }

    function test_Vault_Accounting_processAccounting_multipleAssets(
        uint256 wethAmount,
        uint256 wbtcAmount,
        uint256 methAmount
    ) public {
        // Bound inputs to reasonable ranges
        wethAmount = bound(wethAmount, 1 ether, 10_000 ether);
        wbtcAmount = bound(wbtcAmount, 1e6, 1000e8); // 0.01 to 100 WBTC
        methAmount = bound(methAmount, 1 ether, 10_000 ether);

        uint256 expectedTotalAssets;
        uint256 expectedTotalSupply;
        bool success;
        uint256 yieldEarned;

        // Initial deposit of WETH through deposit function
        vm.startPrank(alice);
        uint256 shares = vault.deposit(wethAmount, alice);
        expectedTotalAssets += wethAmount;
        expectedTotalSupply += shares;
        vm.stopPrank();

        // Direct transfer of WETH
        deal(alice, wethAmount);
        (success,) = MC.WETH.call{value: wethAmount}("");
        assertTrue(success, "WETH transfer failed");
        vm.prank(alice);
        IERC20(MC.WETH).transfer(address(vault), wethAmount);
        expectedTotalAssets += wethAmount;
        yieldEarned += wethAmount;
        // Direct transfer of WBTC
        deal(MC.WBTC, alice, wbtcAmount);
        vm.prank(alice);
        IERC20(MC.WBTC).transfer(address(vault), wbtcAmount);
        uint256 wbtcRate = IProvider(MC.PROVIDER).getRate(MC.WBTC);
        expectedTotalAssets += (wbtcAmount * wbtcRate) / (10 ** 8); // WBTC has 8 decimals
        yieldEarned += (wbtcAmount * wbtcRate) / (10 ** 8);

        // Direct transfer of METH
        deal(MC.METH, alice, methAmount);
        vm.prank(alice);
        IERC20(MC.METH).transfer(address(vault), methAmount);
        uint256 methRate = IProvider(MC.PROVIDER).getRate(MC.METH);
        expectedTotalAssets += (methAmount * methRate) / (10 ** 18);
        yieldEarned += (methAmount * methRate) / (10 ** 18);

        address hooks = address(vault.hooks());
        uint256 performanceFee = FeeHooks(hooks).performanceFee();
        uint256 performanceFeeAmount = (yieldEarned * performanceFee) / 1e18;
        uint256 performanceFeeShares;
        {
            uint256 vaultTotalSupplyBefore = vault.totalSupply();
            vault.processAccounting();
            uint256 vaultTotalSupplyAfter = vault.totalSupply();
            performanceFeeShares = vaultTotalSupplyAfter - vaultTotalSupplyBefore;
            assertApproxEqAbs(
                vaultTotalSupplyAfter,
                vaultTotalSupplyBefore + performanceFeeShares,
                1,
                "vault total supply should be equal to vault total supply before plus performance fee shares"
            );
            address performanceFeeRecipient = FeeHooks(address(hooks)).performanceFeeRecipient();
            assertApproxEqAbs(
                vault.balanceOf(performanceFeeRecipient),
                performanceFeeShares,
                1,
                "fee manager balance should be equal to performance fee shares"
            );

            // Check that the assets represented by performanceFeeShares are less than or equal to the calculated performanceFeeAmount
            assertLe(
                vault.convertToAssets(performanceFeeShares),
                performanceFeeAmount,
                "performance fee shares (in assets) should not exceed performance fee amount"
            );

            // The error is proportionate to the multiplication factor of the exchange rate
            // The reason for this is that the shares minted are inversely proportionate
            // to to the exchange rate
            // Therefore if exchange rate increases a lot the amount of shares minted will be less
            // higher rate increase means higher error
            assertApproxEqAbs(
                vault.convertToAssets(performanceFeeShares),
                performanceFeeAmount,
                1e5,
                "performance fee shares should be equal to performance fee amount"
            );
        }

        uint256 totalAssets = vault.totalAssets();
        assertEq(totalAssets, expectedTotalAssets, "totalAssets should match expected");
        uint256 totalSupply = vault.totalSupply();
        assertEq(totalSupply, expectedTotalSupply + performanceFeeShares, "totalSupply should match expected");
    }

    function test_mintPerformanceFee_OnlyCallableByHooks() public {
        address hooks = address(vault.hooks());
        vm.startPrank(alice);
        vm.expectRevert(abi.encodeWithSelector(IVault.CallerNotHooks.selector));
        vault.mintShares(alice, 1);
        vm.stopPrank();

        vm.startPrank(hooks);
        vault.mintShares(alice, 1);
        vm.stopPrank();

        assertEq(vault.balanceOf(alice), 1);
    }

    /*//////////////////////////////////////////////////////////////
                    ACCOUNTING EDGE CASES
    //////////////////////////////////////////////////////////////*/

    /**
     * @notice Test totalAssets underflow scenario
     * @dev HIGH #4: subTotalAssets can underflow if accounting goes wrong
     */
    function test_Accounting_UnderflowRisk() public {
        // Deposit
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        // Allocate to buffer
        allocateToBuffer(100 ether);

        // Withdraw
        vm.prank(alice);
        vault.withdraw(50 ether, alice, alice);

        // Total assets should be 50 ether
        assertEq(vault.totalAssets(), 50 ether, "Total assets should be 50");
    }

    /**
     * @notice Test rounding accumulation
     * @dev Multiple operations with rounding can accumulate errors
     */
    function test_Accounting_RoundingAccumulation() public {
        uint256 depositAmount = 1 ether + 1; // Odd amount for rounding

        for (uint256 i = 0; i < 10; i++) {
            vm.prank(alice);
            uint256 shares = vault.deposit(depositAmount, alice);

            allocateToBuffer(depositAmount);

            vm.prank(alice);
            vault.redeem(shares, alice, alice);
        }

        // After multiple round trips, total assets should be minimal (dust)
        assertLt(vault.totalAssets(), 1000, "Only dust remaining");
    }

    /**
     * @notice Test zero shares minted scenario
     * @dev Depositing very small amount with inflated share price
     */
    function test_Accounting_ZeroSharesMinted() public {
        // Deposit large amount first to establish share price
        vm.prank(alice);
        vault.deposit(100_000 ether, alice);

        // Donate to inflate share price
        vm.prank(bob);
        weth.transfer(address(vault), 100_000 ether);
        vault.processAccounting();

        // Deposit tiny amount - should mint 0 shares
        uint256 tinyDeposit = 1; // 1 wei

        vm.startPrank(bob);
        weth.approve(address(vault), tinyDeposit);
        uint256 shares = vault.deposit(tinyDeposit, bob);
        vm.stopPrank();

        assertEq(shares, 0, "Tiny deposit mints 0 shares");
    }

    /**
     * @notice Test dust amounts in conversions
     * @dev Very small amounts can round to zero
     */
    function test_Accounting_DustConversions() public view {
        uint256 shares = vault.convertToShares(1);
        uint256 assetsBack = vault.convertToAssets(shares);

        assertEq(assetsBack, 1, "Dust amount conversion");
    }

    /**
     * @notice Test minimum deposit behavior
     */
    function test_Accounting_MinimumDeposit() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(1, alice);

        assertEq(shares, 1, "Can deposit 1 wei");
    }

    /**
     * @notice Test totalAssets vs actual balance discrepancy
     * @dev totalAssets tracking can diverge from actual balances
     */
    function test_Accounting_TotalAssetsDivergence() public {
        // Deposit
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        assertEq(vault.totalAssets(), 100 ether, "Total assets = 100");
        assertEq(weth.balanceOf(address(vault)), 100 ether, "Actual balance = 100");

        // Direct transfer creates divergence
        vm.prank(bob);
        weth.transfer(address(vault), 50 ether);

        assertEq(weth.balanceOf(address(vault)), 150 ether, "Actual balance = 150");
        assertEq(vault.totalAssets(), 100 ether, "Total assets still 100 (stale)");

        // processAccounting syncs them
        vault.processAccounting();
        assertEq(vault.totalAssets(), 150 ether, "Total assets synced to 150");
    }

    /**
     * @notice Test processAccounting with no assets
     */
    function test_Accounting_ProcessAccountingEmpty() public {
        vault.processAccounting();
        assertEq(vault.totalAssets(), 0, "Total assets should be 0");
    }

    /**
     * @notice Test deposit then immediate redeem
     */
    function test_Accounting_DepositRedeemRoundtrip() public {
        uint256 depositAmount = 100 ether;

        vm.prank(alice);
        uint256 shares = vault.deposit(depositAmount, alice);

        allocateToBuffer(depositAmount);

        vm.prank(alice);
        uint256 assets = vault.redeem(shares, alice, alice);

        uint256 expectedAssets = depositAmount - vault._feeOnTotal(depositAmount, alice);
        assertEq(assets, expectedAssets, "Should get back deposit amount minus fees");
    }

    /**
     * @notice Test multiple users deposit and withdraw invariant
     */
    function test_Accounting_MultiUserInvariant() public {
        // Alice deposits
        vm.prank(alice);
        uint256 aliceShares = vault.deposit(100 ether, alice);

        // Bob deposits
        vm.prank(bob);
        uint256 bobShares = vault.deposit(200 ether, bob);

        assertEq(vault.totalAssets(), 300 ether, "Total assets = 300");

        uint256 aliceValue = vault.convertToAssets(aliceShares);
        uint256 bobValue = vault.convertToAssets(bobShares);

        assertApproxEqAbs(aliceValue + bobValue, 300 ether, 2, "Sum of shares = total assets");

        allocateToBuffer(300 ether);

        // Alice withdraws half
        vm.prank(alice);
        vault.redeem(aliceShares / 2, alice, alice);

        // Invariant should still hold
        uint256 totalAssets = vault.totalAssets();
        aliceValue = vault.convertToAssets(vault.balanceOf(alice));
        bobValue = vault.convertToAssets(vault.balanceOf(bob));

        assertApproxEqAbs(aliceValue + bobValue, totalAssets, 100, "Invariant maintained");
    }

    /**
     * @notice Fuzz test extreme deposit values
     */
    function testFuzz_Accounting_ExtremeValues(uint256 amount) public {
        amount = bound(amount, 1 ether, 1_000_000 ether);

        vm.startPrank(alice);
        uint256 shares = vault.deposit(amount, alice);

        assertApproxEqRel(shares, amount, 0.01e18, "Shares roughly equal to amount");
        vm.stopPrank();
    }

    /**
     * @notice Test deposit zero amount
     */
    function test_Accounting_DepositZero() public {
        vm.prank(alice);
        uint256 shares = vault.deposit(0, alice);
        assertEq(shares, 0, "Zero deposit should mint zero shares");
    }

    /**
     * @notice Test withdraw zero amount
     */
    function test_Accounting_WithdrawZero() public {
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        allocateToBuffer(100 ether);

        vm.prank(alice);
        uint256 shares = vault.withdraw(0, alice, alice);

        assertEq(shares, 0, "Zero withdraw should burn zero shares");
    }

    /**
     * @notice Test processAccounting gas cost
     */
    function test_Accounting_ProcessAccountingGasCost() public {
        uint256 gasBefore = gasleft();
        vault.processAccounting();
        uint256 gasUsed = gasBefore - gasleft();

        assertLt(gasUsed, 500_000, "Process accounting gas cost reasonable");
    }

    /**
     * @notice Test totalAssets consistency between cached and computed values
     */
    function test_Accounting_TotalAssetsConsistency() public {
        vm.prank(alice);
        vault.deposit(100 ether, alice);

        uint256 cachedTotal = vault.totalAssets();
        uint256 computedTotal = vault.computeTotalAssets();

        assertEq(cachedTotal, computedTotal, "Cached and computed should match");

        // Direct transfer makes cached stale
        vm.prank(bob);
        weth.transfer(address(vault), 50 ether);

        cachedTotal = vault.totalAssets();
        assertEq(cachedTotal, 100 ether, "Cached is stale");

        computedTotal = vault.computeTotalAssets();
        assertEq(computedTotal, 150 ether, "Computed is fresh");

        // processAccounting syncs
        vault.processAccounting();
        assertEq(vault.totalAssets(), 150 ether, "Cached updated");
    }
}
