// SPDX-License-Identifier: MIT
pragma solidity ^0.8.19;

contract PriceOracle {
    mapping(address => uint256) public prices;
    address public admin;
    
    event PriceUpdated(address indexed asset, uint256 price);
    
    modifier onlyAdmin() {
        require(msg.sender == admin, "Only admin");
        _;
    }
    
    constructor() {
        admin = msg.sender;
    }
    
    function setPrice(address asset, uint256 price) external onlyAdmin {
        prices[asset] = price;
        emit PriceUpdated(asset, price);
    }
    
    function getPrice(address asset) external view returns (uint256) {
        uint256 price = prices[asset];
        require(price > 0, "Price not set");
        return price;
    }
    
    function setAdmin(address newAdmin) external onlyAdmin {
        admin = newAdmin;
    }
}