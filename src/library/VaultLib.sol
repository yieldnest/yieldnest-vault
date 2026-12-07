// SPDX-License-Identifier: BSD-3-Clause
pragma solidity ^0.8.24;

import {IVault} from "src/interface/IVault.sol";
import {IProvider} from "src/interface/IProvider.sol";
import {Math, IERC20} from "src/Common.sol";
import {Guard} from "src/module/Guard.sol";
import {IHooks} from "src/interface/IHooks.sol";
import {HooksLib} from "src/library/HooksLib.sol";

library VaultLib {
    using Math for uint256;

    /// @custom:storage-location erc7201:openzeppelin.storage.ERC20
    struct ERC20Storage {
        mapping(address account => uint256) balances;
        mapping(address account => mapping(address spender => uint256)) allowances;
        uint256 totalSupply;
        string name;
        string symbol;
    }

    /**
     * @notice Get the ERC20 storage.
     * @return $ The ERC20 storage.
     */
    function getERC20Storage() public pure returns (ERC20Storage storage $) {
        assembly {
            // keccak256(abi.encode(uint256(keccak256("openzeppelin.storage.ERC20")) - 1)) & ~bytes32(uint256(0xff))
            $.slot := 0x52c63247e1f47db19d5ce0460030c497f067ca4cebf71ba98eeadabe20bace00
        }
    }

    /**
     * @notice Get the vault storage.
     * @return $ The vault storage.
     */
    function getVaultStorage() public pure returns (IVault.VaultStorage storage $) {
        assembly {
            // keccak256("yieldnest.storage.vault")
            $.slot := 0x22cdba5640455d74cb7564fb236bbbbaf66b93a0cc1bd221f1ee2a6b2d0a2427
        }
    }

    /**
     * @notice Get the asset storage.
     * @return $ The asset storage.
     */
    function getAssetStorage() public pure returns (IVault.AssetStorage storage $) {
        assembly {
            // keccak256("yieldnest.storage.asset")
            $.slot := 0x2dd192a2474c87efcf5ffda906a4b4f8a678b0e41f9245666251cfed8041e680
        }
    }

    /**
     * @notice Returns whether an asset exists in the vault asset list.
     * @param asset_ The address of the asset.
     */
    function hasAsset(address asset_) public view returns (bool) {
        IVault.AssetStorage storage assetStorage = getAssetStorage();
        IVault.AssetParams memory assetParams = assetStorage.assets[asset_];
        return assetStorage.list[assetParams.index] == asset_;
    }

    /**
     * @notice Get the processor storage.
     * @return $ The processor storage.
     */
    function getProcessorStorage() public pure returns (IVault.ProcessorStorage storage $) {
        assembly {
            // keccak256("yieldnest.storage.proc")
            $.slot := 0x52bb806a772c899365572e319d3d6f49ed2259348d19ab0da8abccd4bd46abb5
        }
    }

    /**
     * @notice Get the fee storage.
     * @return $ The fee storage.
     */
    function getFeeStorage() public pure returns (IVault.FeeStorage storage $) {
        assembly {
            // keccak256("yieldnest.storage.fees")
            $.slot := 0xde924653ae91bd33356774e603163bd5862c93462f31acccae5f965be6e6599b
        }
    }

    /**
     * @notice Get the hooks storage.
     * @return $ The hooks storage.
     */
    function getHooksStorage() public pure returns (IVault.HooksStorage storage $) {
        assembly {
            // keccak256("yieldnest.storage.hooks")
            $.slot := 0x888cd7e3a42ecdcdcee277d5e88e97f4970beef9c0100f5a9297676fe5dfa12f
        }
    }

    function initialize(
        bool paused_,
        uint8 decimals_,
        bool countNativeAsset_,
        bool alwaysComputeTotalAssets_,
        uint256 defaultAssetIndex_
    ) public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        vaultStorage.paused = paused_;
        if (decimals_ == 0) {
            revert IVault.InvalidDecimals();
        }
        vaultStorage.decimals = decimals_;
        vaultStorage.countNativeAsset = countNativeAsset_;
        vaultStorage.alwaysComputeTotalAssets = alwaysComputeTotalAssets_;

        // The defaultAssetIndex must be 0 or 1 because:
        // 1. When an asset is deleted, it's replaced with the last asset in the array
        // 2. The base asset (index 0) and default asset should never be deleted
        // 3. Therefore, they must be the first two positions in the array
        // 4. Or if defaultAssetIndex is 0, then the base asset is also the default asset
        if (defaultAssetIndex_ > 1) {
            revert IVault.InvalidDefaultAssetIndex(defaultAssetIndex_);
        }
        vaultStorage.defaultAssetIndex = defaultAssetIndex_;
    }

    /**
     * @notice Adds a new asset to the vault.
     * @param asset_ The address of the asset.
     * @param active_ Whether the asset is active or not.
     */
    function addAsset(address asset_, uint8 decimals_, bool active_) public {
        if (asset_ == address(0)) {
            revert IVault.ZeroAddress();
        }

        IVault.AssetStorage storage assetStorage = getAssetStorage();
        uint256 index = assetStorage.list.length;

        IVault.VaultStorage storage vaultStorage = getVaultStorage();

        // if native asset is counted the Base Asset should match the decimals count.
        if (index == 0 && vaultStorage.countNativeAsset && decimals_ != 18) {
            revert IVault.InvalidNativeAssetDecimals(decimals_);
        }

        // If this is the first asset, check that its decimals are the same as the vault's decimals
        if (index == 0 && decimals_ != vaultStorage.decimals) {
            revert IVault.InvalidAssetDecimals(decimals_);
        }

        // If this is not the first asset, check that its decimals are not higher than the base asset
        if (index > 0) {
            uint8 baseAssetDecimals = assetStorage.assets[assetStorage.list[0]].decimals;
            if (decimals_ > baseAssetDecimals) {
                revert IVault.InvalidAssetDecimals(decimals_);
            }
        }

        // Check if trying to add the Base Asset again
        if (index > 0 && asset_ == assetStorage.list[0]) {
            revert IVault.DuplicateAsset(asset_);
        }

        if (index > 0 && assetStorage.assets[asset_].index != 0) {
            revert IVault.DuplicateAsset(asset_);
        }
        assetStorage.assets[asset_] = IVault.AssetParams({active: active_, index: index, decimals: decimals_});
        assetStorage.list.push(asset_);

        emit IVault.NewAsset(asset_, decimals_, index);
    }

    /**
     * @notice Updates an existing asset's parameters in the vault.
     * @param index The index of the asset to update.
     * @param fields The AssetUpdateFields struct containing the updated fields.
     */
    function updateAsset(uint256 index, IVault.AssetUpdateFields calldata fields) public {
        IVault.AssetStorage storage assetStorage = getAssetStorage();
        if (index >= assetStorage.list.length) {
            revert IVault.InvalidAsset(address(0));
        }

        address asset_ = assetStorage.list[index];
        IVault.AssetParams storage assetParams = assetStorage.assets[asset_];
        assetParams.active = fields.active;
        emit IVault.UpdateAsset(index, asset_, fields);
    }

    /**
     * @notice Deletes an existing asset from the vault.
     * @param index The index of the asset to delete.
     */
    function deleteAsset(uint256 index) public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        if (index == 0) revert IVault.BaseAsset();
        if (index == vaultStorage.defaultAssetIndex) revert IVault.DefaultAsset();

        IVault.AssetStorage storage assetStorage = getAssetStorage();
        if (index >= assetStorage.list.length) {
            revert IVault.InvalidAsset(address(0));
        }
        address asset_ = assetStorage.list[index];
        if (IERC20(asset_).balanceOf(address(this)) > 0) {
            revert IVault.AssetNotEmpty(asset_);
        }

        assetStorage.list[index] = assetStorage.list[assetStorage.list.length - 1];
        assetStorage.list.pop();
        delete assetStorage.assets[asset_];

        // Update the index for the asset that was moved to the deleted position
        if (index < assetStorage.list.length) {
            // index can never be the defaultAssetIndex, therefore defaultAssetIndex does not change.
            // since defaultAssetIndex is always 0 or 1, and never deleted.
            address movedAsset = assetStorage.list[index];
            assetStorage.assets[movedAsset].index = index;
        }

        emit IVault.DeleteAsset(index, asset_);
    }

    /**
     * @notice Converts an asset amount to base units.
     * @dev SECURITY: computation assumes provider ensures rate is accurate and safeguards against manipulation.
     * @param asset_ The address of the asset.
     * @param assets The amount of the asset.
     * @param rounding The rounding direction.
     * @return baseAssets The equivalent amount in base units.
     */
    function convertAssetToBase(address asset_, uint256 assets, Math.Rounding rounding)
        public
        view
        returns (uint256 baseAssets)
    {
        if (asset_ == address(0)) revert IVault.ZeroAddress();
        uint256 rate = IProvider(getVaultStorage().provider).getRate(asset_);
        baseAssets = assets.mulDiv(rate, 10 ** (getAssetStorage().assets[asset_].decimals), rounding);
    }

    /**
     * @notice Converts a base amount to asset units.
     * @dev SECURITY: computation assumes provider ensures rate is accurate and safeguards against manipulation.
     * @param asset_ The address of the asset.
     * @param baseAssets The amount of the assets in base units.
     * @param rounding The rounding direction.
     * @return assets The equivalent amount in asset units.
     */
    function convertBaseToAsset(address asset_, uint256 baseAssets, Math.Rounding rounding)
        public
        view
        returns (uint256 assets)
    {
        if (asset_ == address(0)) revert IVault.ZeroAddress();
        uint256 rate = IProvider(getVaultStorage().provider).getRate(asset_);
        assets = baseAssets.mulDiv(10 ** (getAssetStorage().assets[asset_].decimals), rate, rounding);
    }

    /**
     * @notice Adds a given amount of base assets to the total assets.
     * @param baseAssets The amount of base assets to add.
     */
    function addTotalAssets(uint256 baseAssets) public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        if (!vaultStorage.alwaysComputeTotalAssets) {
            uint256 previousTotal = vaultStorage.totalAssets;
            vaultStorage.totalAssets = previousTotal + baseAssets;
            emit IVault.TotalAssetsAdded(previousTotal, baseAssets);
        }
    }

    /**
     * @notice Subtracts a given amount of base assets from the total assets.
     * @param baseAssets The amount of base assets to subtract.
     */
    function subTotalAssets(uint256 baseAssets) public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        if (!vaultStorage.alwaysComputeTotalAssets) {
            // May revert on underflow when withdrawn assets are valued higher than stored total assets.
            //Mitigated by seeding the vault to create enough of a buffer for error.
            uint256 previousTotal = vaultStorage.totalAssets;
            vaultStorage.totalAssets = previousTotal - baseAssets;
            emit IVault.TotalAssetsSubtracted(previousTotal, baseAssets);
        }
    }

    /**
     * @notice Converts a given amount of shares to assets.
     * @param asset_ The address of the asset.
     * @param shares The amount of shares to convert.
     * @param rounding The rounding direction.
     * @return assets The amount of assets.
     * @return baseAssets The amount of base assets.
     */
    function convertToAssets(address asset_, uint256 shares, Math.Rounding rounding)
        public
        view
        returns (uint256 assets, uint256 baseAssets)
    {
        uint256 totalAssets = IVault(address(this)).totalBaseAssets();
        uint256 totalSupply = getERC20Storage().totalSupply;
        baseAssets = shares.mulDiv(totalAssets + 1, totalSupply + 1, rounding);
        assets = IVault(address(this)).convert(asset_, baseAssets, rounding, IVault.Conversion.BASE_TO_ASSET);
    }

    /**
     * @notice Converts a given amount of assets to shares.
     * @param asset_ The address of the asset.
     * @param assets The amount of assets to convert.
     * @param rounding The rounding direction.
     * @return shares The amount of shares.
     * @return baseAssets The amount of base assets.
     */
    function convertToShares(address asset_, uint256 assets, Math.Rounding rounding)
        public
        view
        returns (uint256 shares, uint256 baseAssets)
    {
        uint256 totalAssets = IVault(address(this)).totalBaseAssets();
        uint256 totalSupply = getERC20Storage().totalSupply;
        baseAssets = IVault(address(this)).convert(asset_, assets, rounding, IVault.Conversion.ASSET_TO_BASE);
        shares = baseAssets.mulDiv(totalSupply + 1, totalAssets + 1, rounding);
    }

    /**
     * @notice Sets the processor rule for a given contract address and function signature.
     * @param target The address of the target contract.
     * @param functionSig The function signature.
     * @param rule The function rule.
     */
    function setProcessorRule(address target, bytes4 functionSig, IVault.FunctionRule calldata rule) public {
        getProcessorStorage().rules[target][functionSig] = rule;
        emit IVault.SetProcessorRule(target, functionSig, rule);
    }

    /**
     * @notice Library version: Sets multiple processor rules for given contract addresses and function signatures.
     * @param target Array of target contract addresses.
     * @param functionSig Array of function signatures.
     * @param rule Array of function rules.
     */
    function setProcessorRules(
        address[] calldata target,
        bytes4[] calldata functionSig,
        IVault.FunctionRule[] calldata rule
    ) public {
        uint256 targetLength = target.length;
        if (targetLength != functionSig.length || targetLength != rule.length) {
            revert IVault.InvalidArray();
        }
        for (uint256 i = 0; i < targetLength; i++) {
            setProcessorRule(target[i], functionSig[i], rule[i]);
        }
    }

    /**
     * @notice Sets the provider.
     * @param provider_ The address of the provider.
     */
    function setProvider(address provider_) public {
        if (provider_ == address(0)) {
            revert IVault.ZeroAddress();
        }
        address previousProvider = getVaultStorage().provider;
        getVaultStorage().provider = provider_;
        emit IVault.SetProvider(previousProvider, provider_);
    }

    /**
     * @notice Sets the buffer strategy.
     * @param buffer_ The address of the buffer strategy.
     * @dev SECURITY: buffer=address(0) allowed - disables ERC4626 redeem/withdraw calls.
     */
    function setBuffer(address buffer_) public {
        address previousBuffer = getVaultStorage().buffer;
        getVaultStorage().buffer = buffer_;
        emit IVault.SetBuffer(previousBuffer, buffer_);
    }

    function setAlwaysComputeTotalAssets(bool alwaysComputeTotalAssets_) public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        bool previous = vaultStorage.alwaysComputeTotalAssets;
        vaultStorage.alwaysComputeTotalAssets = alwaysComputeTotalAssets_;
        emit IVault.SetAlwaysComputeTotalAssets(previous, alwaysComputeTotalAssets_);
    }

    /**
     * @notice Pauses vault operations.
     */
    function pause() public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        if (vaultStorage.paused) {
            revert IVault.Paused();
        }

        vaultStorage.paused = true;
        emit IVault.Pause(true);
    }

    /**
     * @notice Resumes vault operations after confirming a provider is configured.
     */
    function unpause() public {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();
        if (!vaultStorage.paused) {
            revert IVault.Unpaused();
        }
        if (vaultStorage.provider == address(0)) {
            revert IVault.ProviderNotSet();
        }

        vaultStorage.paused = false;
        emit IVault.Pause(false);
    }

    /**
     * @notice Computes the total assets in the vault.
     * @return totalBaseBalance The total base balance of the vault.
     */
    function computeTotalAssets() public view returns (uint256 totalBaseBalance) {
        IVault.VaultStorage storage vaultStorage = getVaultStorage();

        // Assumes native asset has same decimals as asset() (the base asset)
        totalBaseBalance = vaultStorage.countNativeAsset ? address(this).balance : 0;

        IVault.AssetStorage storage assetStorage = getAssetStorage();
        address[] memory assetList = assetStorage.list;
        uint256 assetListLength = assetList.length;

        for (uint256 i = 0; i < assetListLength; i++) {
            uint256 balance = IERC20(assetList[i]).balanceOf(address(this));
            if (balance == 0) continue;
            totalBaseBalance += IVault(address(this)).convert(
                assetList[i], balance, Math.Rounding.Floor, IVault.Conversion.ASSET_TO_BASE
            );
        }
    }

    function updateTotalAssets() public returns (uint256 totalBaseAssets) {
        totalBaseAssets = IVault(address(this)).computeTotalAssets();
        getVaultStorage().totalAssets = totalBaseAssets;
    }

    /**
     * @notice Processes the accounting of the vault by calculating the total base balance.
     */
    function processAccounting() public {
        IVault _vault = IVault(address(this));
        IVault.VaultStorage storage vaultStorage = getVaultStorage();

        uint256 totalAssetsBeforeAccounting = _vault.totalAssets();
        uint256 totalSupplyBeforeAccounting = _vault.totalSupply();
        uint256 totalBaseAssetsBeforeAccounting = vaultStorage.totalAssets;

        // The before hook MUST NOT mint shares: totalSupplyBeforeAccounting is captured above and passed to the after hook.
        IHooks hooks_ = _vault.hooks();
        HooksLib.beforeProcessAccounting(
            hooks_,
            IHooks.BeforeProcessAccountingParams({
                totalAssetsBeforeAccounting: totalAssetsBeforeAccounting,
                totalSupplyBeforeAccounting: totalSupplyBeforeAccounting,
                totalBaseAssetsBeforeAccounting: totalBaseAssetsBeforeAccounting
            })
        );

        uint256 totalBaseAssetsAfterAccounting = updateTotalAssets();

        // solhint-disable-next-line not-rely-on-time
        emit IVault.ProcessAccounting(block.timestamp, totalBaseAssetsBeforeAccounting, totalBaseAssetsAfterAccounting);

        // handle after hook call
        HooksLib.afterProcessAccounting(
            hooks_,
            IHooks.AfterProcessAccountingParams({
                totalAssetsBeforeAccounting: totalAssetsBeforeAccounting,
                totalAssetsAfterAccounting: _vault.totalAssets(),
                totalSupplyBeforeAccounting: totalSupplyBeforeAccounting,
                totalSupplyAfterAccounting: _vault.totalSupply(),
                totalBaseAssetsBeforeAccounting: totalBaseAssetsBeforeAccounting,
                totalBaseAssetsAfterAccounting: totalBaseAssetsAfterAccounting
            })
        );
    }

    /**
     * @notice Processes a series of calls to target contracts.
     * @param targets The addresses of the target contracts.
     * @param values The values to send with the calls.
     * @param data The calldata for the calls.
     * @return returnData The return data from the calls.
     */
    function processor(address[] calldata targets, uint256[] memory values, bytes[] calldata data)
        public
        returns (bytes[] memory returnData)
    {
        uint256 targetsLength = targets.length;
        returnData = new bytes[](targetsLength);

        for (uint256 i = 0; i < targetsLength; i++) {
            Guard.validateCall(targets[i], values[i], data[i]);

            (bool success, bytes memory returnData_) = targets[i].call{value: values[i]}(data[i]);
            if (!success) {
                revert IVault.ProcessFailed(data[i], returnData_);
            }
            returnData[i] = returnData_;
        }
        emit IVault.ProcessSuccess(targets, values, returnData);
    }
}
