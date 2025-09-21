// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

contract InterestRateModel {
    uint256 private constant BASE_RATE = 2e16; // 2% base rate
    uint256 private constant MULTIPLIER = 1e17; // 10% slope
    uint256 private constant JUMP_MULTIPLIER = 5e17; // 50% jump
    uint256 private constant KINK = 8e17; // 80% utilization kink
    
    function getBorrowRate(
        uint256 cash,
        uint256 borrows,
        uint256 reserves
    ) public pure returns (uint256) {
        uint256 util = getUtilization(cash, borrows, reserves);
        
        if (util <= KINK) {
            return ((util * MULTIPLIER) / 1e18) + BASE_RATE;
        } else {
            uint256 normalRate = ((KINK * MULTIPLIER) / 1e18) + BASE_RATE;
            uint256 excessUtil = util - KINK;
            return ((excessUtil * JUMP_MULTIPLIER) / 1e18) + normalRate;
        }
    }
    
    function getSupplyRate(
        uint256 cash,
        uint256 borrows,
        uint256 reserves,
        uint256 reserveFactor
    ) public pure returns (uint256) {
        uint256 util = getUtilization(cash, borrows, reserves);
        uint256 borrowRate = getBorrowRate(cash, borrows, reserves);
        uint256 rateToPool = borrowRate * (1e18 - reserveFactor) / 1e18;
        return (util * rateToPool) / 1e18;
    }
    
    function getUtilization(
        uint256 cash,
        uint256 borrows,
        uint256 reserves
    ) public pure returns (uint256) {
        if (borrows == 0) return 0;
        return (borrows * 1e18) / (cash + borrows - reserves);
    }
}