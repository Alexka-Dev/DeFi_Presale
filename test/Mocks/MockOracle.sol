// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

contract MockOracle {
    int256 private _price;
    uint256 private _updatedAt;

    constructor(int256 initialPrice) {
        _price = initialPrice;
        _updatedAt = block.timestamp;
    }
    function updatePrice(int256 newPrice) external {
        _price = newPrice;
    }
    function setTimestamp(uint256 newTimestamp) external {
        _updatedAt = newTimestamp;
    }
    function latestRoundData()
        external
        view
        returns (uint80, int256, uint256, uint256, uint80)
    {
        return (1, _price, 0, _updatedAt, 1);
    }
}
