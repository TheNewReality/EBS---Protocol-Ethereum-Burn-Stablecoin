// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

/**
 * @title TimelockController
 * @notice Контроллер временной блокировки для безопасного управления протоколом
 * @dev Реализует задержку перед выполнением административных операций.
 *      Используется вместе с Gnosis Safe для мультиподписного управления.
 *
 * Порядок работы:
 * 1. Администратор планирует операцию через schedule()
 * 2. Проходит минимальная задержка (minDelay)
 * 3. Любой может выполнить операцию через execute()
 */
contract TimelockController {
    // ============================================
    // STATE
    // ============================================

    /// @notice Минимальная задержка между планированием и выполнением
    uint256 public minDelay;

    /// @notice Администратор (мультиподпись)
    address public admin;

    /// @notice Pending администратор
    address public pendingAdmin;

    /// @notice Хэши запланированных операций
    mapping(bytes32 => bool) public queuedTransactions;

    // ============================================
    // EVENTS
    // ============================================

    event OperationScheduled(
        bytes32 operationHash,
        address indexed target,
        uint256 value,
        bytes data,
        uint256 executionTime
    );

    event OperationExecuted(bytes32 operationHash);

    event OperationCancelled(bytes32 operationHash);

    event MinDelayChanged(uint256 oldDelay, uint256 newDelay);

    event AdminTransferStarted(address indexed oldAdmin, address indexed newAdmin);

    event AdminTransferred(address indexed oldAdmin, address indexed newAdmin);

    // ============================================
    // MODIFIERS
    // ============================================

    modifier onlyAdmin() {
        require(msg.sender == admin, "Timelock: caller is not admin");
        _;
    }

    // ============================================
    // CONSTRUCTOR
    // ============================================

    /**
     * @notice Инициализация Timelock
     * @param _admin Адрес администратора (адрес Gnosis Safe)
     * @param _minDelay Минимальная задержка в секундах (рекомендуется 48 часов)
     */
    constructor(address _admin, uint256 _minDelay) {
        require(_admin != address(0), "Timelock: zero admin");
        require(_minDelay >= 1 hours, "Timelock: delay too short");
        admin = _admin;
        minDelay = _minDelay;
    }

    // ============================================
    // ADMIN FUNCTIONS
    // ============================================

    /**
     * @notice Планирование операции
     * @dev Только администратор может планировать операции
     * @param target Адрес целевого контракта
     * @param value Количество ETH для отправки
     * @param data Данные вызова
     * @param executionTime Время выполнения (block.timestamp + delay)
     * @return operationHash Хэш операции
     */
    function schedule(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 executionTime
    ) external onlyAdmin returns (bytes32 operationHash) {
        require(executionTime >= block.timestamp + minDelay, "Timelock: insufficient delay");

        operationHash = hashOperation(target, value, data, executionTime);
        require(!queuedTransactions[operationHash], "Timelock: operation already queued");

        queuedTransactions[operationHash] = true;

        emit OperationScheduled(operationHash, target, value, data, executionTime);
    }

    /**
     * @notice Отмена запланированной операции
     * @dev Только администратор может отменять
     * @param target Адрес целевого контракта
     * @param value Количество ETH для отправки
     * @param data Данные вызова
     * @param executionTime Время выполнения
     */
    function cancel(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 executionTime
    ) external onlyAdmin {
        bytes32 operationHash = hashOperation(target, value, data, executionTime);
        require(queuedTransactions[operationHash], "Timelock: operation not queued");

        queuedTransactions[operationHash] = false;

        emit OperationCancelled(operationHash);
    }

    /**
     * @notice Выполнение запланированной операции
     * @dev Может вызвать любой после истечения задержки
     * @param target Адрес целевого контракта
     * @param value Количество ETH для отправки
     * @param data Данные вызова
     * @param executionTime Время выполнения
     */
    function execute(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 executionTime
    ) external payable returns (bytes memory returnData) {
        bytes32 operationHash = hashOperation(target, value, data, executionTime);
        require(queuedTransactions[operationHash], "Timelock: operation not queued");
        require(block.timestamp >= executionTime, "Timelock: delay not elapsed");

        queuedTransactions[operationHash] = false;

        // Выполняем вызов через call
        (bool success, bytes memory _returnData) = target.call{value: value}(data);
        require(success, "Timelock: execution failed");

        emit OperationExecuted(operationHash);

        return _returnData;
    }

    // ============================================
    // ADMIN MANAGEMENT
    // ============================================

    /**
     * @notice Начало передачи прав администратора
     * @dev Двухэтапная передача для безопасности
     * @param newAdmin Адрес нового администратора
     */
    function transferAdmin(address newAdmin) external onlyAdmin {
        require(newAdmin != address(0), "Timelock: zero address");
        pendingAdmin = newAdmin;
        emit AdminTransferStarted(admin, newAdmin);
    }

    /**
     * @notice Принятие прав администратора
     * @dev Вызывается новым администратором
     */
    function acceptAdmin() external {
        require(msg.sender == pendingAdmin, "Timelock: not pending admin");
        address oldAdmin = admin;
        admin = pendingAdmin;
        pendingAdmin = address(0);
        emit AdminTransferred(oldAdmin, admin);
    }

    /**
     * @notice Изменение минимальной задержки
     * @dev Задержка применяется немедленно для новых операций
     * @param newDelay Новая задержка в секундах
     */
    function setMinDelay(uint256 newDelay) external onlyAdmin {
        require(newDelay >= 1 hours, "Timelock: delay too short");
        emit MinDelayChanged(minDelay, newDelay);
        minDelay = newDelay;
    }

    // ============================================
    // VIEW FUNCTIONS
    // ============================================

    /**
     * @notice Проверка, выполнена ли операция
     * @param operationHash Хэш операции
     * @return true если операция выполнена
     */
    function isOperationDone(bytes32 operationHash) external view returns (bool) {
        return !queuedTransactions[operationHash];
    }

    /**
     * @notice Проверка, готова ли операция к выполнению
     * @param operationHash Хэш операции
     * @param executionTime Время выполнения
     * @return true если готова
     */
    function isOperationReady(bytes32 operationHash, uint256 executionTime) external view returns (bool) {
        return queuedTransactions[operationHash] && block.timestamp >= executionTime;
    }

    /**
     * @notice Вычисление хэша операции
     * @param target Адрес целевого контракта
     * @param value Количество ETH
     * @param data Данные вызова
     * @param executionTime Время выполнения
     * @return operationHash Хэш операции
     */
    function hashOperation(
        address target,
        uint256 value,
        bytes calldata data,
        uint256 executionTime
    ) public pure returns (bytes32 operationHash) {
        return keccak256(abi.encode(target, value, data, executionTime));
    }

    /**
     * @notice Получение ETH, отправленного по ошибке
     */
    receive() external payable {}
}
