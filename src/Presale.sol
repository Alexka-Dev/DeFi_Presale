// SPDX-License-Identifier: MIT
pragma solidity 0.8.29;

import {Ownable} from "lib/openzeppelin-contracts/contracts/access/Ownable.sol";
import {
    IERC20
} from "lib/openzeppelin-contracts/contracts/token/ERC20/IERC20.sol";
import {
    SafeERC20
} from "lib/openzeppelin-contracts/contracts/token/ERC20/utils/SafeERC20.sol";
import {IAggregator} from "src/Interfaces/IAggregator.sol";

contract Presale is Ownable {
    using SafeERC20 for IERC20;

    // --- VARIABLES ---
    IERC20 public immutable saleToken;
    IERC20 public immutable usdt;
    IERC20 public immutable usdc;
    IAggregator public immutable dataFeed;
    address public immutable receiver;

    uint256 public immutable maxSellingAmount;
    uint256 public immutable startingTime;
    uint256 public immutable endingTime; // Se calcula automáticamente
    uint256 public immutable maxPerUser;

    uint256 public immutable PHASE0_PRICE;
    uint256 public immutable PHASE1_PRICE;
    uint256 public immutable PHASE2_PRICE;

    uint256 public totalSold;
    uint256 public currentPhase;

    uint256[2][3] public phases;

    mapping(address => bool) public isBlacklisted;
    mapping(address => uint256) public userTokenBalance;

    event BuyToken(address indexed user, uint256 amount);
    event PhaseUpdated(uint256 newPhase);
    event EmergencyWithdraw(address indexed token, uint256 amount);

    constructor(
        address _saleToken,
        address _usdt,
        address _usdc,
        address _receiver,
        address _oracle,
        uint256 _maxSelling,
        uint256 _startingTime,
        uint256 _maxPerUser,
        uint256[2][3] memory _configPhases,
        uint256 _p0,
        uint256 _p1,
        uint256 _p2
    ) Ownable(msg.sender) {
        // Ajuste 1: endingTime se toma de la configuración de la última fase (Fase 2, Índice 1)
        uint256 _calcEndingTime = _configPhases[2][1];
        require(_startingTime < _calcEndingTime, "Invalid Presale Time.");
        require(_receiver != address(0), "Receiver cannot be zero.");

        saleToken = IERC20(_saleToken);
        usdt = IERC20(_usdt);
        usdc = IERC20(_usdc);
        receiver = _receiver;
        dataFeed = IAggregator(_oracle);

        maxSellingAmount = _maxSelling;
        startingTime = _startingTime;
        endingTime = _calcEndingTime;
        maxPerUser = _maxPerUser;

        PHASE0_PRICE = _p0;
        PHASE1_PRICE = _p1;
        PHASE2_PRICE = _p2;
        phases = _configPhases;

        saleToken.safeTransferFrom(msg.sender, address(this), _maxSelling);
    }

    // --- BUY FUNCTIONS ---

    function buyWithStableCoin(address _token, uint256 _amount) external {
        require(
            _token == address(usdc) || _token == address(usdt),
            "Invalid token."
        );
        require(_amount > 0, "Amount must be > 0");

        _validateState();
        _updatePhase(); // Ajuste 2: Actualizar fase antes de pedir el precio

        uint256 currentPrice = getCurrentPrice();
        // Ajuste 3: Fórmula simplificada (Amount en 6 dec -> 18 dec) / Price (6 dec) = Tokens (18 dec)
        uint256 tokenToReceive = (_amount * 1e18) / currentPrice;

        _processPurchase(msg.sender, tokenToReceive);
        IERC20(_token).safeTransferFrom(msg.sender, receiver, _amount);
    }

    function buyWithEth() external payable {
        _validateState();
        _updatePhase(); // Ajuste 2: Actualizar fase antes de pedir el precio
        require(msg.value > 0, "Insuficient balance, 0 ETH.");

        uint256 ethPrice = getEthPrice();
        // USD value en 18 decimales
        uint256 usdValue18Decimals = (msg.value * ethPrice) / 1e18;
        // (USD 18 dec * 1e6) / Price 6 dec = Tokens 18 dec
        uint256 tokenToReceive = (usdValue18Decimals * 1e6) / getCurrentPrice();

        _processPurchase(msg.sender, tokenToReceive);

        (bool success, ) = receiver.call{value: msg.value}("");
        require(success, "Eth transfer failed.");
    }

    // --- INTERNAL FUNCTIONS ---

    function _validateState() internal view {
        require(!isBlacklisted[msg.sender], "User is blacklisted.");
        require(block.timestamp >= startingTime, "Presale not starting yet.");
        require(block.timestamp <= endingTime, "Presale is ended.");
    }

    function getCurrentPrice() public view returns (uint256) {
        if (currentPhase == 0) return PHASE0_PRICE;
        if (currentPhase == 1) return PHASE1_PRICE;
        return PHASE2_PRICE;
    }

    function _processPurchase(address _user, uint256 _amount) internal {
        // Eliminado el require de fase aquí para que _updatePhase sea el único control de flujo
        require(totalSold + _amount <= maxSellingAmount, "Sold out.");
        require(
            userTokenBalance[_user] + _amount <= maxPerUser,
            "Exceeds max token per user."
        );

        totalSold += _amount;
        userTokenBalance[_user] += _amount;

        emit BuyToken(_user, _amount);
    }

    function _updatePhase() internal {
        uint256 oldPhase = currentPhase;
        // Bucle para saltar múltiples fases si es necesario por tiempo o volumen
        while (
            currentPhase < 2 &&
            (block.timestamp >= phases[currentPhase][1] ||
                totalSold >= phases[currentPhase][0])
        ) {
            currentPhase++;
        }
        if (oldPhase != currentPhase) emit PhaseUpdated(currentPhase);
    }

    function getEthPrice() public view returns (uint256) {
        (
            uint80 roundId,
            int256 price,
            ,
            uint256 updatedAt,
            uint80 answeredInRound
        ) = dataFeed.latestRoundData();

        // Ajuste 4: Validaciones de seguridad para el Oráculo
        require(price > 0, "Invalid oracle price.");
        require(updatedAt > 0, "Incomplete round.");
        require(answeredInRound >= roundId, "Stale price.");
        require(
            block.timestamp - updatedAt < 25 hours,
            "Oracle price too old."
        );

        return uint256(price) * 1e10; // Convertir 8 dec de Chainlink a 18 dec
    }

    function claimTokens() external {
        require(block.timestamp > endingTime, "Presale not ended.");
        uint256 amount = userTokenBalance[msg.sender];
        require(amount > 0, "Nothing to claim.");

        userTokenBalance[msg.sender] = 0;
        saleToken.safeTransfer(msg.sender, amount);
    }

    // --- ADMIN ---

    function setBlacklist(address _user, bool _status) external onlyOwner {
        isBlacklisted[_user] = _status;
    }

    function emergencyWithdrawERC20(
        address _tokenAddress,
        uint256 _amount
    ) external onlyOwner {
        if (_tokenAddress == address(saleToken)) {
            require(block.timestamp > endingTime, "Presale has not ended yet.");
        }
        IERC20(_tokenAddress).safeTransfer(msg.sender, _amount);
        emit EmergencyWithdraw(_tokenAddress, _amount);
    }
}
