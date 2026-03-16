// SPDX-License-Identifier: MIT
pragma solidity ^0.8.29;

import {Test} from "lib/forge-std/src/Test.sol";
import {Presale} from "../src/Presale.sol";
import {MockToken} from "./Mocks/MockToken.sol";
import {MockOracle} from "./Mocks/MockOracle.sol";
import {RejectEth} from "./Mocks/RejectEth.sol";

// ─────────────────────────────────────────────────────────────────────────────
// CÓMO PENSAR PARA ESCRIBIR TESTS
//
// Regla 1: cada require() en el contrato = 1 test que lo rompe (revert)
//                                        + 1 test que lo pasa  (success)
//
// Regla 2: cada cambio de estado = 1 assertion que verifica el nuevo valor
//          (totalSold, userTokenBalance, currentPhase, isBlacklisted...)
//
// Regla 3: cada efecto externo = 1 assertion
//          (transferencias de tokens, ETH enviado, eventos emitidos)
//
// Con esas 3 reglas aplicadas sistemáticamente llegas al 100% de coverage.
// ─────────────────────────────────────────────────────────────────────────────

contract PresaleTest is Test {
    Presale public presale;
    MockToken public saleToken;
    MockToken public usdt;
    MockToken public usdc;
    MockOracle public oracle;

    uint public startingTime;
    uint public endingTime;

    address public owner = address(1);
    address public buyer = address(2);
    address public receiver = address(3);
    uint256[2][3] public phasesConfig;
    // Precios reales (6 decimales)
    uint256 p0 = 500_000; // $0.50
    uint256 p1 = 750_000; // $0.75
    uint256 p2 = 1_000_000; // $1.00

    uint256 maxSelling = 1_000_000 * 1e18;
    uint256 maxPerUser = 10_000 * 1e18;

    function setUp() public {
        vm.startPrank(owner);

        // Desplegamos Mocks
        saleToken = new MockToken("Sale", "SL", 18);
        usdt = new MockToken("USDT", "USDT", 6);
        usdc = new MockToken("USDC", "USDC", 6);
        oracle = new MockOracle(3000 * 1e8); // ETH a $3000
        oracle.setTimestamp(block.timestamp);
        startingTime = block.timestamp + 1 days;
        endingTime = startingTime + 7 days;

        // Configuración de Fases (Límite acumulado y Tiempo)
        phasesConfig[0] = [uint256(300_000 * 1e18), startingTime + 1 days];
        phasesConfig[1] = [uint256(600_000 * 1e18), startingTime + 2 days];
        phasesConfig[2] = [uint256(1_000_000 * 1e18), endingTime];

        // El owner aprueba los tokens para el constructor
        saleToken.mint(owner, maxSelling);
        saleToken.approve(
            vm.computeCreateAddress(owner, vm.getNonce(owner)),
            maxSelling
        );

        presale = new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(oracle),
            maxSelling,
            startingTime,
            maxPerUser,
            phasesConfig,
            p0,
            p1,
            p2
        );
        endingTime = presale.endingTime();
        vm.stopPrank();

        // Fondos para el comprador
        usdt.mint(buyer, 10_000 * 1e6);
        usdc.mint(buyer, 10_000 * 1e6);
        vm.deal(buyer, 10 ether);
    }

    // --- TESTS DE COMPRA ---

    function testBuyWithStableCoins() public {
        vm.warp(startingTime + 1);
        oracle.setTimestamp(block.timestamp);
        address[2] memory tokens = [address(usdt), address(usdc)];

        for (uint i = 0; i < tokens.length; i++) {
            address currentToken = tokens[i];
            uint256 amount = 100 * 1e6;

            vm.startPrank(buyer);

            MockToken(currentToken).approve(address(presale), amount);

            uint256 balanceBefore = presale.userTokenBalance(buyer);
            presale.buyWithStableCoin(currentToken, amount);

            // Verificamos que el balance subió (100 / 0.5 = 200 tokens)
            assertEq(
                presale.userTokenBalance(buyer),
                balanceBefore + 200 * 1e18,
                "Error: The balance didn't increase as much as expected."
            );
            vm.stopPrank();
        }
    }

    function testBuyWithEth() public {
        vm.warp(startingTime + 1);
        oracle.setTimestamp(block.timestamp);
        vm.startPrank(buyer);
        // 0.1 ETH * $3000 = $300. $300 / $0.50 = 600 tokens
        presale.buyWithEth{value: 0.1 ether}();
        assertEq(presale.userTokenBalance(buyer), 600 * 1e18);
        vm.stopPrank();
    }

    // --- TESTS DE FASES (Lógica Automática) ---

    function testUpdatePhaseByTime() public {
        // Saltamos al tiempo de la fase 1
        vm.warp(phasesConfig[0][1] + 1);
        oracle.setTimestamp(block.timestamp);

        vm.prank(buyer);
        presale.buyWithEth{value: 0.1 ether}();

        assertEq(presale.currentPhase(), 1);
    }

    function testPriceChangeInPhase1() public {
        uint256 phase0EndTime = presale.phases(0, 1);
        warpAndSync(phase0EndTime + 1); // <--- Sincronizado

        vm.prank(buyer);
        presale.buyWithEth{value: 1 wei}();

        assertEq(presale.currentPhase(), 1);
        assertEq(presale.getCurrentPrice(), p1);
    }

    function testPriceChangeInPhase2AtTheEnd() public {
        warpAndSync(startingTime + 6 days); // <--- Sincronizado

        vm.prank(buyer);
        presale.buyWithEth{value: 1 wei}();

        assertEq(presale.currentPhase(), 2);
        assertEq(presale.getCurrentPrice(), p2);
    }

    function testPhaseTransitionByVolume() public {
        // 1. Definimos cuántos tokens necesitamos para agotar la Fase 0 (300,000)
        // Como cada usuario solo puede comprar 10,000, usaremos un bucle para simular 30 compradores
        vm.warp(startingTime + 1);
        uint256 phase0Limit = 300_000 * 1e18;
        uint256 tokensPerBuyer = 10_000 * 1e18;
        uint256 buyersNeeded = phase0Limit / tokensPerBuyer;

        for (uint256 i = 0; i < buyersNeeded; i++) {
            address currentBuyer = address(uint160(100 + i)); // Creamos direcciones dinámicas (100, 101, 102...)

            // Les damos dinero y aprobamos
            usdt.mint(currentBuyer, 5000 * 1e6); // $5,000 * $0.50 = 10,000 tokens

            vm.startPrank(currentBuyer);
            usdt.approve(address(presale), 5000 * 1e6);
            presale.buyWithStableCoin(address(usdt), 5000 * 1e6);
            vm.stopPrank();
        }

        // 2. En este punto, totalSold debería ser 300,000.
        // La fase NO cambia hasta que se procesa una compra O se llama a _updatePhase.
        // Vamos a forzar la actualización con una compra pequeña de un nuevo usuario.
        address newBuyer = address(999);
        usdt.mint(newBuyer, 100 * 1e6);

        vm.startPrank(newBuyer);
        usdt.approve(address(presale), 100 * 1e6);

        // Esta compra disparará el _updatePhase() antes de calcular su propio precio
        presale.buyWithStableCoin(address(usdt), 100 * 1e6);
        vm.stopPrank();

        // 3. Verificaciones
        assertEq(
            presale.currentPhase(),
            1,
            "It should have jumped to Phase 1 due to volume."
        );
        assertEq(
            presale.getCurrentPrice(),
            p1,
            "Price should now be p1 ($0.75)."
        );
        uint256 expectedTokens = (100 * 1e6 * 1e18) / p1;
        assertEq(
            presale.userTokenBalance(newBuyer),
            expectedTokens,
            "Last buyer didn't receive the correct amount to phase 1 price."
        );
    }

    // --- TESTS DE SEGURIDAD (Reverts) ---
    function testRevertIfUserIsBlacklisted() public {
        vm.prank(owner);
        presale.setBlacklist(buyer, true); // Baneado

        vm.startPrank(buyer);
        usdt.approve(address(presale), 100 * 1e6);
        vm.expectRevert("User is blacklisted.");
        presale.buyWithStableCoin(address(usdt), 100 * 1e6);
        vm.stopPrank();
    }

    function testRevertValidateStateNotStarted() public {
        vm.warp(startingTime - 1); // Un segundo antes de empezar
        vm.prank(buyer);
        vm.expectRevert("Presale not starting yet."); // Ajusta al mensaje real de _validateState
        presale.buyWithEth{value: 1 ether}();
    }

    function testRevertBuyAfterEndingTime() public {
        // Viajamos un segundo después del cierre total (día 7 + 1 segundo)
        vm.warp(endingTime + 1);

        vm.prank(buyer);
        vm.expectRevert("Presale is ended."); // Asegúrate que el mensaje sea igual al de tu contrato
        presale.buyWithEth{value: 0.1 ether}();
    }

    function testRevertInvalidStablecoin() public {
        MockToken randomToken = new MockToken("Fake", "FK", 6);
        randomToken.mint(buyer, 100 * 1e6);

        vm.warp(startingTime + 1);

        vm.startPrank(buyer);
        randomToken.approve(address(presale), 100 * 1e6);
        vm.expectRevert("Invalid token.");
        presale.buyWithStableCoin(address(randomToken), 100 * 1e6);
        vm.stopPrank();
    }

    function testRevertPresaleNotStarted() public {
        // Creamos una nueva preventa que empiece en el futuro
        uint256[2][3] memory config;
        config[0] = [uint256(300_000 * 1e18), block.timestamp + 10 days];

        vm.startPrank(owner);

        saleToken.mint(owner, maxSelling);
        saleToken.approve(
            vm.computeCreateAddress(owner, vm.getNonce(owner)),
            maxSelling
        );

        Presale futurePresale = new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(oracle),
            maxSelling,
            startingTime,
            maxPerUser,
            phasesConfig,
            p0,
            p1,
            p2
        );
        vm.stopPrank();

        // Intentar comprar hoy (antes de que empiece)
        vm.prank(buyer);
        vm.expectRevert("Presale not starting yet.");
        futurePresale.buyWithEth{value: 1 ether}();
    }

    function testRevertIfPresaleEnded() public {
        warpAndSync(endingTime + 1 hours); // Sincronizamos para que pase el check del oráculo primero

        vm.prank(buyer);
        vm.expectRevert("Presale is ended.");
        presale.buyWithEth{value: 1 ether}();
    }

    function testRevertExceedsMaxPerUser() public {
        vm.warp(startingTime + 1);
        oracle.setTimestamp(block.timestamp);

        vm.startPrank(buyer);
        usdt.approve(address(presale), 6000 * 1e6); // $6000 / $0.5 = 12,000 tokens (>10k limite)
        vm.expectRevert("Exceeds max token per user.");
        presale.buyWithStableCoin(address(usdt), 6000 * 1e6);
        vm.stopPrank();
    }

    function testRevertInvalidOraclePrice() public {
        // 1. Desplegamos el oráculo malo PRIMERO para que no afecte el nonce del owner después
        MockOracle badOracle = new MockOracle(0);

        // 2. Iniciamos prank como owner
        vm.startPrank(owner);

        // Le damos tokens al owner
        saleToken.mint(owner, maxSelling);

        // Calculamos la dirección futura sabiendo que el nonce del owner es el actual
        address futureAddress = vm.computeCreateAddress(
            owner,
            vm.getNonce(owner)
        );

        // Damos el approve a esa dirección calculada
        saleToken.approve(futureAddress, maxSelling);

        uint256[2][3] memory config;
        config[0] = [uint256(300_000 * 1e18), block.timestamp + 1 days];
        config[1] = [uint256(600_000 * 1e18), block.timestamp + 2 days];
        config[2] = [uint256(1_000_000 * 1e18), block.timestamp + 3 days];
        // 3. Desplegamos la preventa con el oráculo malo
        Presale badPresale = new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            receiver,
            address(badOracle), // <--- El oráculo que devuelve 0
            maxSelling,
            block.timestamp,
            maxPerUser,
            config,
            p0,
            p1,
            p2
        );
        vm.stopPrank();

        // 4. El comprador intenta comprar.
        // Esto debería disparar el require(price > 0, "Invalid oracle price.") en getEthPrice()
        vm.prank(buyer);
        vm.expectRevert("Invalid oracle price.");
        badPresale.buyWithEth{value: 1 ether}();
    }

    function testRevertEthTransferFailed() public {
        RejectEth rejector = new RejectEth();
        vm.startPrank(owner);

        // Sincronizamos tiempos coherentes
        uint256 start = block.timestamp + 1 hours;
        uint256[2][3] memory config;
        config[0] = [uint256(300_000 * 1e18), start + 1 days];
        config[1] = [uint256(600_000 * 1e18), start + 2 days];
        config[2] = [uint256(1_000_000 * 1e18), start + 3 days];

        saleToken.mint(owner, maxSelling);
        saleToken.approve(
            vm.computeCreateAddress(owner, vm.getNonce(owner)),
            maxSelling
        );

        Presale failEthPresale = new Presale(
            address(saleToken),
            address(usdt),
            address(usdc),
            address(rejector),
            address(oracle),
            maxSelling,
            start,
            maxPerUser,
            config,
            p0,
            p1,
            p2
        );
        vm.stopPrank();

        warpAndSync(start + 1); // Activar preventa
        vm.prank(buyer);
        vm.expectRevert("Eth transfer failed.");
        failEthPresale.buyWithEth{value: 1 ether}();
    }

    function testRevertClaimNothing() public {
        vm.warp(endingTime + 1); // Terminamos la preventa
        vm.prank(buyer);
        vm.expectRevert("Nothing to claim.");
        presale.claimTokens();
    }

    // --- CLAIM & ADMIN TESTS ---

    function testClaimTokensSuccess() public {
        vm.warp(startingTime + 1);
        oracle.setTimestamp(block.timestamp);
        // 1. Comprar
        vm.prank(buyer);
        presale.buyWithEth{value: 0.1 ether}(); // 600 tokens

        vm.warp(endingTime + 1);
        oracle.setTimestamp(block.timestamp);

        uint256 balBefore = saleToken.balanceOf(buyer);
        vm.prank(buyer);
        presale.claimTokens();

        assertEq(saleToken.balanceOf(buyer), balBefore + 600 * 1e18);
    }

    function testEmergencyWithdrawOtherTokens() public {
        // Simulamos que alguien envía USDT por error al contrato
        usdt.mint(address(presale), 1000 * 1e6);

        uint256 balanceBefore = usdt.balanceOf(owner);
        vm.prank(owner);
        presale.emergencyWithdrawERC20(address(usdt), 1000 * 1e6);

        // El owner debe poder retirarlos incluso si la preventa no ha terminado
        assertEq(usdt.balanceOf(owner), balanceBefore + 1000 * 1e6);
    }

    function testEmergencyWithdrawSaleTokenAfterEnd() public {
        warpAndSync(endingTime + 1 days); // Aseguramos que terminó por mucho

        uint256 contractBalance = saleToken.balanceOf(address(presale));
        uint256 ownerBefore = saleToken.balanceOf(owner);

        vm.prank(owner);
        presale.emergencyWithdrawERC20(address(saleToken), contractBalance);

        assertEq(saleToken.balanceOf(owner), ownerBefore + contractBalance);
    }

    function testEmergencyWithdrawProtection() public {
        vm.startPrank(owner);
        vm.expectRevert("Presale has not ended yet.");
        presale.emergencyWithdrawERC20(address(saleToken), 100);
        vm.stopPrank();
    }

    function warpAndSync(uint256 _time) public {
        vm.warp(_time);
        oracle.setTimestamp(_time);
    }
}
