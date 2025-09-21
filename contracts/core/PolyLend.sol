// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

import "../tokens/TestToken.sol";
import "./InterestRateModel.sol";
import "./PriceOracle.sol";

contract PolyLend {
    // ========== State Variables ==========
    
    struct Market {
        bool isListed;
        uint256 collateralFactor; // e.g., 7500 = 75%
        uint256 totalSupply;
        uint256 totalBorrows;
        mapping(address => uint256) userSupplies;
        mapping(address => uint256) userBorrows;
    }
    
    mapping(address => Market) public markets;
    mapping(address => address[]) public userAssets;
    mapping(address => mapping(address => bool)) public userHasAsset;
    
    InterestRateModel public interestModel;
    PriceOracle public priceOracle;
    address public owner;
    
    // ========== Events ==========
    
    event MarketListed(address indexed asset);
    event Supply(address indexed user, address indexed asset, uint256 amount);
    event Withdraw(address indexed user, address indexed asset, uint256 amount);
    event Borrow(address indexed user, address indexed asset, uint256 amount);
    event Repay(address indexed user, address indexed asset, uint256 amount);
    event Liquidation(address indexed liquidator, address indexed borrower, uint256 amount);
    
    // ========== Constructor ==========
    
    constructor(address _interestModel, address _priceOracle) {
        interestModel = InterestRateModel(_interestModel);
        priceOracle = PriceOracle(_priceOracle);
        owner = msg.sender;
    }
    
    modifier onlyOwner() {
        require(msg.sender == owner, "Only owner");
        _;
    }
    
    // ========== Admin Functions ==========
    
    function listMarket(address asset, uint256 collateralFactor) external onlyOwner {
        require(!markets[asset].isListed, "Already listed");
        require(collateralFactor <= 9000, "Factor too high");
        
        markets[asset].isListed = true;
        markets[asset].collateralFactor = collateralFactor;
        
        emit MarketListed(asset);
    }
    
    // ========== User Functions ==========
    
    function supply(address asset, uint256 amount) external {
        Market storage market = markets[asset];
        require(market.isListed, "Market not listed");
        
        // Transfer tokens from user
        TestToken(asset).transferFrom(msg.sender, address(this), amount);
        
        // Update state
        market.userSupplies[msg.sender] += amount;
        market.totalSupply += amount;
        
        // Track user assets
        if (!userHasAsset[msg.sender][asset]) {
            userHasAsset[msg.sender][asset] = true;
            userAssets[msg.sender].push(asset);
        }
        
        emit Supply(msg.sender, asset, amount);
    }
    
    function withdraw(address asset, uint256 amount) external {
        Market storage market = markets[asset];
        require(market.userSupplies[msg.sender] >= amount, "Insufficient balance");
        
        // Update state
        market.userSupplies[msg.sender] -= amount;
        market.totalSupply -= amount;
        
        // Check health factor
        require(getHealthFactor(msg.sender) >= 1e18, "Undercollateralized");
        
        // Transfer tokens to user
        TestToken(asset).transfer(msg.sender, amount);
        
        emit Withdraw(msg.sender, asset, amount);
    }
    
    function borrow(address asset, uint256 amount) external {
        Market storage market = markets[asset];
        require(market.isListed, "Market not listed");
        
        // Check liquidity
        uint256 cash = TestToken(asset).balanceOf(address(this));
        require(cash >= amount, "Insufficient liquidity");
        
        // Update state
        market.userBorrows[msg.sender] += amount;
        market.totalBorrows += amount;
        
        // Track user assets
        if (!userHasAsset[msg.sender][asset]) {
            userHasAsset[msg.sender][asset] = true;
            userAssets[msg.sender].push(asset);
        }
        
        // Check health factor
        require(getHealthFactor(msg.sender) >= 1e18, "Insufficient collateral");
        
        // Transfer tokens to user
        TestToken(asset).transfer(msg.sender, amount);
        
        emit Borrow(msg.sender, asset, amount);
    }
    
    function repay(address asset, uint256 amount) external {
        Market storage market = markets[asset];
        uint256 borrowBalance = market.userBorrows[msg.sender];
        
        uint256 repayAmount = amount > borrowBalance ? borrowBalance : amount;
        
        // Transfer tokens from user
        TestToken(asset).transferFrom(msg.sender, address(this), repayAmount);
        
        // Update state
        market.userBorrows[msg.sender] -= repayAmount;
        market.totalBorrows -= repayAmount;
        
        emit Repay(msg.sender, asset, repayAmount);
    }
    
    function liquidate(address borrower, address collateralAsset, address debtAsset, uint256 amount) external {
        require(getHealthFactor(borrower) < 1e18, "Cannot liquidate healthy position");
        
        Market storage collateralMarket = markets[collateralAsset];
        Market storage debtMarket = markets[debtAsset];
        
        // Liquidator repays debt
        TestToken(debtAsset).transferFrom(msg.sender, address(this), amount);
        debtMarket.userBorrows[borrower] -= amount;
        debtMarket.totalBorrows -= amount;
        
        // Calculate collateral to seize (with 5% bonus)
        uint256 debtValue = amount * priceOracle.getPrice(debtAsset) / 1e18;
        uint256 collateralValue = debtValue * 105 / 100; // 5% bonus
        uint256 collateralAmount = collateralValue * 1e18 / priceOracle.getPrice(collateralAsset);
        
        // Transfer collateral from borrower to liquidator
        collateralMarket.userSupplies[borrower] -= collateralAmount;
        collateralMarket.totalSupply -= collateralAmount;
        TestToken(collateralAsset).transfer(msg.sender, collateralAmount);
        
        emit Liquidation(msg.sender, borrower, amount);
    }
    
    // ========== View Functions ==========
    
    function getHealthFactor(address user) public view returns (uint256) {
        uint256 totalCollateralValue = 0;
        uint256 totalBorrowValue = 0;
        
        address[] memory assets = userAssets[user];
        
        for (uint256 i = 0; i < assets.length; i++) {
            address asset = assets[i];
            Market storage market = markets[asset];
            
            // Add collateral value
            uint256 supplyBalance = market.userSupplies[user];
            if (supplyBalance > 0) {
                uint256 assetPrice = priceOracle.getPrice(asset);
                uint256 supplyValue = supplyBalance * assetPrice / 1e18;
                totalCollateralValue += supplyValue * market.collateralFactor / 10000;
            }
            
            // Add borrow value
            uint256 borrowBalance = market.userBorrows[user];
            if (borrowBalance > 0) {
                uint256 assetPrice = priceOracle.getPrice(asset);
                totalBorrowValue += borrowBalance * assetPrice / 1e18;
            }
        }
        
        if (totalBorrowValue == 0) return type(uint256).max;
        return totalCollateralValue * 1e18 / totalBorrowValue;
    }
    
    function getUserSupply(address user, address asset) external view returns (uint256) {
        return markets[asset].userSupplies[user];
    }
    
    function getUserBorrow(address user, address asset) external view returns (uint256) {
        return markets[asset].userBorrows[user];
    }
    
    function getMarketCash(address asset) external view returns (uint256) {
        return TestToken(asset).balanceOf(address(this));
    }
    
    function getMarketData(address asset) external view returns (
        uint256 totalSupply,
        uint256 totalBorrows,
        uint256 cash,
        uint256 borrowRate,
        uint256 supplyRate
    ) {
        Market storage market = markets[asset];
        totalSupply = market.totalSupply;
        totalBorrows = market.totalBorrows;
        cash = TestToken(asset).balanceOf(address(this));
        borrowRate = interestModel.getBorrowRate(cash, totalBorrows, 0);
        supplyRate = interestModel.getSupplyRate(cash, totalBorrows, 0, 1000);
    }
}