// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

// Contrato auxiliar para forzar el fallo de ETH
contract RejectEth {
    fallback() external payable {
        revert();
    }
    receive() external payable {
        revert();
    }
}
