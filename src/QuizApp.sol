// SPDX-License-Identifier: MIT
// Compatible with OpenZeppelin Contracts ^5.4.0
pragma solidity ^0.8.27;

import {AccessControlUpgradeable} from "@openzeppelin/contracts-upgradeable/access/AccessControlUpgradeable.sol";
import {Initializable} from "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import {PausableUpgradeable} from "@openzeppelin/contracts-upgradeable/utils/PausableUpgradeable.sol";

contract QuizApp is Initializable, PausableUpgradeable, AccessControlUpgradeable {
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");



   struct Quiz {
    string cid; // IPFS content identifier (quiz metadata + questions)
    bytes32 answersHash; // keccak256(abi.encode(quizId, correctAnswersArray))
    uint8 numQuestions; // Number of questions in the quiz
    uint256 startsAt; // Quiz start timestamp
    uint256 endsAt; // Quiz end timestamp
    
    uint16 pointsPerQuestion; // Points awarded per correct question (e.g. 10)
    uint16 rewardThreshold;   // Minimum points to earn reward (instead of raw correct count)
    
    // string rewardTokenURI; // Metadata URI for the reward NFT
    address creator; // Quiz creator address
    
    bool isFinalized; // Whether correct answers have been revealed
    uint8[] revealedAnswers; // Correct answers (revealed after finalization)
    
    uint256 totalParticipants; // Number of registered participants
}


    struct PlayerSubmission {
        uint8[] answers; // Player's submitted answers
        uint256 submittedAt; // Submission timestamp
        bool hasSubmitted; // Whether player has submitted answers
        bool hasSettled; // Whether score has been settled
        uint8 score; // Player's final score
        bool hasClaimedReward; // Whether player has claimed NFT reward
    }

    // State variables
    mapping(uint256 => Quiz) public quizzes;
    mapping(uint256 => mapping(address => PlayerSubmission))
        public playerSubmissions;
    mapping(uint256 => mapping(address => bool)) public registeredPlayers;

    uint256 public nextQuizId = 1;
    uint256 public nextTokenId = 1;

    // Events
    event QuizCreated(
        uint256 indexed quizId,
        address indexed creator,
        string cid,
        uint256 startsAt,
        uint256 endsAt
    );

    event PlayerRegistered(uint256 indexed quizId, address indexed player);

    event AnswersSubmitted(
        uint256 indexed quizId,
        address indexed player,
        uint8[] answers,
        uint256 submittedAt
    );

    event QuizFinalized(uint256 indexed quizId, uint8[] correctAnswers);

    event ScoreSettled(
        uint256 indexed quizId,
        address indexed player,
        uint8 score
    );

    event RewardClaimed(
        uint256 indexed quizId,
        address indexed player,
        uint256 tokenId
    );




    /// @custom:oz-upgrades-unsafe-allow constructor
   constructor(
        address defaultAdmin,
        address pauser
    ) ERC721("QuizApp Rewards", "QUIZ") {
        _grantRole(DEFAULT_ADMIN_ROLE, defaultAdmin);
        _grantRole(PAUSER_ROLE, defaultAdmin);
        _grantRole(QUIZ_CREATOR_ROLE, defaultAdmin);
    }

    
    function initialize(address defaultAdmin, address pauser) public initializer {
        __Pausable_init();
        __AccessControl_init();

        _grantRole(DEFAULT_ADMIN_ROLE, defaultAdmin);
        _grantRole(PAUSER_ROLE, pauser);
    }

    function pause() public onlyRole(PAUSER_ROLE) {
        _pause();
    }

    function unpause() public onlyRole(PAUSER_ROLE) {
        _unpause();
    }
}
