// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

interface IERC20 {
    function transfer(address to, uint256 amount) external returns (bool);
    function transferFrom(address from, address to, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
    function allowance(address owner, address spender) external view returns (uint256);
    function decimals() external view returns (uint8);
    function symbol() external view returns (string memory);
}

interface IERC8004 {
    function registerAgent(string calldata agentCard, bytes32 domain) external returns (address agentId);
    function getAgentCard(address agentId) external view returns (string memory);
    function getAgentDomain(address agentId) external view returns (bytes32);
    function submitAttestation(address agentId, bytes32 attestationType, bytes calldata data) external;
    function getAttestations(address agentId) external view returns (bytes32[] memory, bytes[] memory);
}

contract SynthOS is IERC8004 {
    // Errors
    error Unauthorized();
    error InvalidInput();
    error InsufficientFunds();
    error InsufficientAllowance();
    error TransferFailed();
    error AgentNotFound();
    error ReentrancyDetected();
    error FeeTooHigh();
    error ContractPaused();
    error EmergencyModeActive();
    
    // Constants
    IERC20 public immutable TOKEN;
    address public immutable deployer;
    uint8 public immutable TOKEN_DECIMALS;
    uint256 public immutable INITIAL_FEE;
    uint256 public constant MAX_FEE_MULTIPLIER = 100;
    
    // Storage
    struct Agent {
        address creator;
        string name;
        string agentCard;
        bytes32 domain;
        uint32 createdAt;
        uint32 lastActivity;
        bool active;
        bool emergencyStop;
    }
    
    struct Attestation {
        address attester;
        bytes32 attestationType;
        bytes data;
        uint32 timestamp;
        bool valid;
    }
    
    // Core mappings
    mapping(address => Agent) public agents;
    mapping(address => address[]) public userAgents;
    mapping(address => Attestation[]) public attestations;
    mapping(address => uint256) public reputation;
    mapping(bytes32 => bool) public usedDomains;
    mapping(address => bool) public authorizedManagers;
    
    // State variables
    address[] public allAgents;
    string public tokenSymbol;
    uint256 public creationFee;
    uint256 public totalAgents;
    uint256 public activeAgents;
    uint256 public totalVolume;
    uint256 private agentCounter;
    uint256 private reentrancyLock = 1;
    bool public paused = false;
    bool public emergencyMode = false;
    
    // Events
    event AgentCreated(address indexed agent, address indexed creator, string name, bytes32 indexed domain, uint256 fee);
    event AgentDeactivated(address indexed agent, address indexed deactivatedBy, string reason, bool isEmergency);
    event AgentReactivated(address indexed agent, address indexed reactivatedBy);
    event PaymentSplit(address indexed agent, address indexed sender, uint256 amount, uint256 deployerShare, uint256 creatorShare);
    event AttestationAdded(address indexed agent, address indexed attester, bytes32 indexed attestationType, uint256 index);
    event FeeUpdated(uint256 oldFee, uint256 newFee, address indexed updatedBy);
    event PlatformPaused(address indexed pausedBy, string reason);
    event PlatformUnpaused(address indexed unpausedBy);
    
    // Modifiers
    modifier onlyDeployer() {
        if (msg.sender != deployer) revert Unauthorized();
        _;
    }
    
    modifier onlyAuthorized() {
        if (msg.sender != deployer && !authorizedManagers[msg.sender]) revert Unauthorized();
        _;
    }
    
    modifier nonReentrant() {
        if (reentrancyLock != 1) revert ReentrancyDetected();
        reentrancyLock = 2;
        _;
        reentrancyLock = 1;
    }
    
    modifier whenNotPaused() {
        if (paused) revert ContractPaused();
        _;
    }
    
    modifier whenNotEmergency() {
        if (emergencyMode) revert EmergencyModeActive();
        _;
    }
    
    modifier validAgent(address agent) {
        if (!agents[agent].active || agents[agent].emergencyStop) revert AgentNotFound();
        _;
    }
    
    modifier onlyAgentCreatorOrAuthorized(address agentAddress) {
        if (agents[agentAddress].creator != msg.sender && msg.sender != deployer && !authorizedManagers[msg.sender]) revert Unauthorized();
        _;
    }
    
    constructor(address tokenAddress, uint256 creationFeeAmount) {
        if (tokenAddress == address(0) || creationFeeAmount == 0) revert InvalidInput();
        
        TOKEN = IERC20(tokenAddress);
        deployer = msg.sender;
        creationFee = creationFeeAmount;
        INITIAL_FEE = creationFeeAmount;
        TOKEN_DECIMALS = TOKEN.decimals();
        tokenSymbol = TOKEN.symbol();
    }
    
    // Platform Management
    function addManager(address manager) external onlyDeployer {
        authorizedManagers[manager] = true;
    }
    
    function removeManager(address manager) external onlyDeployer {
        authorizedManagers[manager] = false;
    }
    
    function pausePlatform(string calldata reason) external onlyAuthorized {
        paused = true;
        emit PlatformPaused(msg.sender, reason);
    }
    
    function unpausePlatform() external onlyAuthorized {
        paused = false;
        emit PlatformUnpaused(msg.sender);
    }
    
    function toggleEmergencyMode() external onlyDeployer {
        emergencyMode = !emergencyMode;
    }
    
    // Fee Management
    function updateCreationFee(uint256 newFee) external onlyAuthorized {
        if (newFee == 0 || newFee > INITIAL_FEE * MAX_FEE_MULTIPLIER) revert FeeTooHigh();
        uint256 oldFee = creationFee;
        creationFee = newFee;
        emit FeeUpdated(oldFee, newFee, msg.sender);
    }
    
    function getFeeInfo() external view returns (uint256 currentFee, uint256 initialFee, uint256 maxAllowedFee, string memory feeToken) {
        return (creationFee, INITIAL_FEE, INITIAL_FEE * MAX_FEE_MULTIPLIER, tokenSymbol);
    }
    
    // Core Functions
    function createAgent(string calldata name, string calldata agentCard, bytes32 domain) 
        external nonReentrant whenNotPaused whenNotEmergency returns (address agentAddress) {
        
        if (bytes(name).length == 0 || bytes(name).length > 50 || bytes(agentCard).length == 0 || 
            domain == bytes32(0) || usedDomains[domain]) revert InvalidInput();
        
        uint256 currentFee = creationFee;
        if (TOKEN.balanceOf(msg.sender) < currentFee || TOKEN.allowance(msg.sender, address(this)) < currentFee) revert InsufficientFunds();
        if (!TOKEN.transferFrom(msg.sender, deployer, currentFee)) revert TransferFailed();
        
        agentAddress = address(uint160(uint256(keccak256(abi.encodePacked(msg.sender, name, domain, ++agentCounter, block.timestamp)))));
        
        agents[agentAddress] = Agent({
            creator: msg.sender, name: name, agentCard: agentCard, domain: domain,
            createdAt: uint32(block.timestamp), lastActivity: uint32(block.timestamp), active: true, emergencyStop: false
        });
        
        userAgents[msg.sender].push(agentAddress);
        allAgents.push(agentAddress);
        usedDomains[domain] = true;
        unchecked { ++totalAgents; ++activeAgents; }
        
        emit AgentCreated(agentAddress, msg.sender, name, domain, currentFee);
    }
    
    function sendToAgent(address agentAddress, uint256 amount) external nonReentrant whenNotPaused validAgent(agentAddress) {
        if (amount == 0) revert InvalidInput();
        
        address creator = agents[agentAddress].creator;
        if (TOKEN.balanceOf(msg.sender) < amount || TOKEN.allowance(msg.sender, address(this)) < amount) revert InsufficientFunds();
        
        uint256 deployerShare = amount / 2;
        uint256 creatorShare = amount - deployerShare;
        
        if (!TOKEN.transferFrom(msg.sender, address(this), amount) || 
            !TOKEN.transfer(deployer, deployerShare) || 
            !TOKEN.transfer(creator, creatorShare)) revert TransferFailed();
        
        agents[agentAddress].lastActivity = uint32(block.timestamp);
        unchecked { totalVolume += amount; reputation[agentAddress] += 1; }
        
        emit PaymentSplit(agentAddress, msg.sender, amount, deployerShare, creatorShare);
    }
    
    // Agent Management
    function deactivateAgent(address agentAddress, string calldata reason) external onlyAgentCreatorOrAuthorized(agentAddress) {
        if (!agents[agentAddress].active) revert AgentNotFound();
        
        agents[agentAddress].active = false;
        agents[agentAddress].lastActivity = uint32(block.timestamp);
        
        bool isEmergency = (msg.sender == deployer || authorizedManagers[msg.sender]) && agents[agentAddress].creator != msg.sender;
        if (isEmergency) agents[agentAddress].emergencyStop = true;
        
        unchecked { --activeAgents; }
        emit AgentDeactivated(agentAddress, msg.sender, reason, isEmergency);
    }
    
    function reactivateAgent(address agentAddress) external onlyAgentCreatorOrAuthorized(agentAddress) {
        if (agents[agentAddress].active) revert InvalidInput();
        if (agents[agentAddress].emergencyStop && msg.sender != deployer) revert Unauthorized();
        
        agents[agentAddress].active = true;
        agents[agentAddress].emergencyStop = false;
        agents[agentAddress].lastActivity = uint32(block.timestamp);
        
        unchecked { ++activeAgents; }
        emit AgentReactivated(agentAddress, msg.sender);
    }
    
    // ERC-8004 Functions
    function registerAgent(string calldata, bytes32) external pure override returns (address) {
        return address(0);
    }
    
    function getAgentCard(address agentId) external view override returns (string memory) {
        if (!agents[agentId].active) revert AgentNotFound();
        return agents[agentId].agentCard;
    }
    
    function getAgentDomain(address agentId) external view override returns (bytes32) {
        if (!agents[agentId].active) revert AgentNotFound();
        return agents[agentId].domain;
    }
    
    function submitAttestation(address agentId, bytes32 attestationType, bytes calldata data) 
        external override validAgent(agentId) whenNotPaused {
        
        attestations[agentId].push(Attestation({
            attester: msg.sender, attestationType: attestationType, data: data, 
            timestamp: uint32(block.timestamp), valid: true
        }));
        
        unchecked { reputation[agentId] += 1; }
        agents[agentId].lastActivity = uint32(block.timestamp);
        
        emit AttestationAdded(agentId, msg.sender, attestationType, attestations[agentId].length - 1);
    }
    
    function getAttestations(address agentId) external view override returns (bytes32[] memory types, bytes[] memory data) {
        if (!agents[agentId].active) revert AgentNotFound();
        
        Attestation[] storage agentAttestations = attestations[agentId];
        uint256 validCount = 0;
        
        for (uint256 i = 0; i < agentAttestations.length; ++i) {
            if (agentAttestations[i].valid) ++validCount;
        }
        
        types = new bytes32[](validCount);
        data = new bytes[](validCount);
        
        uint256 validIndex = 0;
        for (uint256 i = 0; i < agentAttestations.length; ++i) {
            if (agentAttestations[i].valid) {
                types[validIndex] = agentAttestations[i].attestationType;
                data[validIndex] = agentAttestations[i].data;
                ++validIndex;
            }
        }
    }
    
    // View Functions - Split to avoid stack too deep
    function getAgent(address agentAddress) external view returns (
        string memory name, address creator, string memory agentCard, bytes32 domain, bool active
    ) {
        Agent storage agent = agents[agentAddress];
        return (agent.name, agent.creator, agent.agentCard, agent.domain, agent.active);
    }
    
    function getAgentStats(address agentAddress) external view returns (
        uint256 reputationScore, uint256 createdAt, uint256 lastActivity, bool emergencyStop
    ) {
        Agent storage agent = agents[agentAddress];
        return (reputation[agentAddress], agent.createdAt, agent.lastActivity, agent.emergencyStop);
    }
    
    function getContractInfo() external view returns (
        address tokenAddress, string memory tokenSymbolStr, uint8 tokenDecimals,
        uint256 currentCreationFee, bool isPaused, bool isEmergencyMode
    ) {
        return (address(TOKEN), tokenSymbol, TOKEN_DECIMALS, creationFee, paused, emergencyMode);
    }
    
    function getPlatformStats() external view returns (uint256 totalAgentsCount, uint256 activeAgentsCount, uint256 totalVolumeProcessed) {
        return (totalAgents, activeAgents, totalVolume);
    }
    
    function getUserAgents(address user) external view returns (address[] memory) {
        return userAgents[user];
    }
    
    function isAgentActive(address agentAddress) external view returns (bool) {
        return agents[agentAddress].active && !agents[agentAddress].emergencyStop;
    }
    
    function canUserTransact(address user, uint256 amount) external view returns (bool hasBalance, bool hasAllowance) {
        uint256 userBalance = TOKEN.balanceOf(user);
        uint256 userAllowance = TOKEN.allowance(user, address(this));
        hasBalance = userBalance >= amount;
        hasAllowance = userAllowance >= amount;
    }
    
    function getUserBalanceInfo(address user) external view returns (uint256 userBalance, uint256 userAllowance) {
        userBalance = TOKEN.balanceOf(user);
        userAllowance = TOKEN.allowance(user, address(this));
    }
    
    function debugCreateAgent(address user) external view returns (
        uint256 userBalance, uint256 userAllowance, uint256 requiredFee, bool canCreate
    ) {
        userBalance = TOKEN.balanceOf(user);
        userAllowance = TOKEN.allowance(user, address(this));
        requiredFee = creationFee;
        canCreate = userBalance >= requiredFee && userAllowance >= requiredFee;
    }
    
    function getTokenInfo() external view returns (string memory tokenSymbolStr) {
        return tokenSymbol;
    }
    
    // Emergency Functions
    function emergencyWithdraw() external onlyDeployer {
        uint256 balance = TOKEN.balanceOf(address(this));
        if (balance > 0) TOKEN.transfer(deployer, balance);
    }
    
    function batchDeactivateAgents(address[] calldata agentAddresses, string calldata reason) external onlyDeployer {
        for (uint256 i = 0; i < agentAddresses.length; ++i) {
            address agentAddress = agentAddresses[i];
            if (agents[agentAddress].active) {
                agents[agentAddress].active = false;
                agents[agentAddress].emergencyStop = true;
                agents[agentAddress].lastActivity = uint32(block.timestamp);
                --activeAgents;
                emit AgentDeactivated(agentAddress, msg.sender, reason, true);
            }
        }
    }
}